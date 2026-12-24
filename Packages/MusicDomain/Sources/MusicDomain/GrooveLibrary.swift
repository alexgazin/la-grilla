import Foundation

// MARK: - 65 · Groove library (drums of generated songs)
//
// Tester feedback on build 64: "the beats themselves and the beat sounds are largely alike between
// different generations", and a request for modern acoustic London jazz (straight or broken
// drumming, ride and brushes, tom patterns, no swing, no boom bap) came back "very hip-hop,
// American". Before this file every generator played a fixed figure per style (the track builder's
// three `percussion` figures, the sketch's three, the backing composer's ready beats), the kit came
// from the genre alone, and jazz had a swung ride over a kick-and-snare backbeat.
//
// `GrooveSpec` says what the drums should feel like (feel, density, energy, kit family, the part's
// role, a seed and the fingerprint of a groove to avoid); `GrooveLibrary` turns it into a pattern of
// a whole part: several distinct grooves per feel, per-part variations (a lighter verse, a chorus
// opened up with ride or crash, a bridge on toms or in half-time), ghost notes, a velocity contour,
// laid-back backbeats and phrase turns, on a kit that really exists (a recorded kit of the catalog
// or a synthesized machine), varied between generations. It also plays the parts' transitions in
// the groove's feel and adds them where a generated song has none.

/// What the drums of a generated part should feel like. Plain values with defaults, so other
/// readers (a style profile, Claude's plan) can map onto it.
public struct GrooveSpec: Codable, Equatable, Hashable, Sendable {
    public enum Feel: String, Codable, CaseIterable, Sendable {
        case straight8, straight16, swing, shuffle, brokenBeat, halfTime, afro, latin, brushesBallad, sparse, fourOnTheFloor, boomBap

        /// English name (the key of `localizedTitle`; changes keep the part's beat name).
        public var title: String {
            switch self {
            case .straight8: "Straight eighths"
            case .straight16: "Straight sixteenths"
            case .swing: "Swing"
            case .shuffle: "Shuffle"
            case .brokenBeat: "Broken beat"
            case .halfTime: "Half-time"
            case .afro: "Afro groove"
            case .latin: "Latin groove"
            case .brushesBallad: "Brush ballad"
            case .sparse: "Minimal beat"
            case .fourOnTheFloor: "Four on the floor"
            case .boomBap: "Boom bap"
            }
        }

        /// The name shown as the part's beat, from the `WholeSong` table (Localizable.strings is frozen).
        public var localizedTitle: String {
            switch self {
            case .straight8: WholeSongStrings.t("Straight eighths")
            case .straight16: WholeSongStrings.t("Straight sixteenths")
            case .swing: WholeSongStrings.t("Swing")
            case .shuffle: WholeSongStrings.t("Shuffle")
            case .brokenBeat: WholeSongStrings.t("Broken beat")
            case .halfTime: WholeSongStrings.t("Half-time")
            case .afro: WholeSongStrings.t("Afro groove")
            case .latin: WholeSongStrings.t("Latin groove")
            case .brushesBallad: WholeSongStrings.t("Brush ballad")
            case .sparse: WholeSongStrings.t("Minimal beat")
            case .fourOnTheFloor: WholeSongStrings.t("Four on the floor")
            case .boomBap: WholeSongStrings.t("Boom bap")
            }
        }

        /// The kit family the feel is usually played on.
        public var usualKit: Kit {
            switch self {
            case .straight8, .straight16, .shuffle: .acoustic
            case .swing: .jazzKit
            case .brokenBeat: .breakbeat
            case .halfTime: .tr808
            case .afro, .latin, .sparse: .percussion
            case .brushesBallad: .brushes
            case .fourOnTheFloor: .tr909
            case .boomBap: .breakbeat
            }
        }

        /// Played lightly: triplet fills, a softer crash.
        public var isSoft: Bool { self == .swing || self == .brushesBallad || self == .sparse }

        /// How far hand-played hits sit from the grid (ticks): loose, natural or on the grid.
        var looseness: Int {
            switch self {
            case .swing, .shuffle, .brushesBallad, .sparse, .brokenBeat, .afro, .latin, .boomBap: 10
            case .straight8, .straight16: 5
            case .halfTime, .fourOnTheFloor: 0
            }
        }
    }

    public enum Kit: String, Codable, CaseIterable, Sendable {
        case acoustic, brushes, jazzKit, tr808, tr909, breakbeat, percussion
        /// Played softly: no hard backbeat, a lighter kick.
        public var isSoft: Bool { self == .brushes || self == .jazzKit || self == .percussion }
        /// A synthesized drum machine.
        public var isMachine: Bool { self == .tr808 || self == .tr909 }
    }

    public enum Role: String, Codable, CaseIterable, Sendable {
        case intro, verse, chorus, bridge, outro
        public init(_ role: RulesBackingComposer.Role) {
            switch role {
            case .intro: self = .intro
            case .verse: self = .verse
            case .chorus: self = .chorus
            case .bridge: self = .bridge
            case .outro: self = .outro
            }
        }
        /// The role a part's name says ("Chorus", «Припев», "Break": bridge).
        public init(section name: String) { self.init(RulesBackingComposer.role(of: name)) }
    }

    public var feel: Feel
    /// 0 sparse … 1 busy (ghost notes, odd sixteenths).
    public var density: Double
    /// 0 calm … 1 loud.
    public var energy: Double
    /// Nil plays the feel's usual kit family.
    public var kit: Kit?
    public var role: Role
    public var seed: UInt64
    /// The groove the last generation played; the library picks another.
    public var avoid: GrooveFingerprint?

    public init(feel: Feel = .straight8, density: Double = 0.5, energy: Double = 0.5, kit: Kit? = nil,
                role: Role = .verse, seed: UInt64 = 0, avoid: GrooveFingerprint? = nil) {
        self.feel = feel; self.density = density; self.energy = energy; self.kit = kit
        self.role = role; self.seed = seed; self.avoid = avoid
    }

    /// The kit family the groove is played on.
    public var kitFamily: Kit { kit ?? feel.usualKit }

    // MARK: Defaults

    /// The usual groove of a genre.
    public static func defaults(for genre: BeatPreset.Genre) -> GrooveSpec {
        switch genre {
        case .trap, .drill, .phonk, .bass: GrooveSpec(feel: .halfTime, kit: .tr808)
        case .boomBap, .lofi: GrooveSpec(feel: .boomBap, kit: .breakbeat)
        case .westCoast: GrooveSpec(feel: .boomBap, kit: .tr808)
        case .rnb, .funk: GrooveSpec(feel: .straight16, kit: .acoustic)
        case .pop, .rock: GrooveSpec(feel: .straight8, kit: .acoustic)
        case .house, .techno: GrooveSpec(feel: .fourOnTheFloor, kit: .tr909)
        case .garage: GrooveSpec(feel: .brokenBeat, kit: .tr909)
        case .dnb: GrooveSpec(feel: .brokenBeat, kit: .breakbeat)
        case .reggaeton: GrooveSpec(feel: .latin, kit: .tr808)
        case .afro, .world: GrooveSpec(feel: .afro, kit: .percussion)
        case .jersey: GrooveSpec(feel: .fourOnTheFloor, kit: .tr808)
        case .synthwave, .chiptune: GrooveSpec(feel: .straight8, kit: .tr909)
        case .electro: GrooveSpec(feel: .straight16, kit: .tr808)
        case .jazz: GrooveSpec(feel: .swing, kit: .jazzKit)
        case .acoustic: GrooveSpec(feel: .straight16, density: 0.4, kit: .percussion)
        }
    }

    /// The groove of a local sketch style (house, boom bap or West Coast hip-hop, jazz).
    public static func defaults(for style: SketchStyle, feel: HipHopFeel = .boomBap) -> GrooveSpec {
        defaults(for: RecordedKits.genre(for: style, feel: feel))
    }

    /// The groove a ready beat stands for: its genre's, with a four-on-the-floor kick, a swing, a
    /// brush or ballad beat read from the beat itself.
    public static func defaults(for preset: BeatPreset) -> GrooveSpec {
        var spec = defaults(for: preset.genre)
        let id = preset.id
        if let kick = preset.lanes.first(where: { $0.pad == 0 }) {
            let steps = Array(BeatPreset.clean(kick.steps))
            if steps.count >= 16, [0, 4, 8, 12].allSatisfy({ steps[$0] != "." }), steps.filter({ $0 != "." }).count <= steps.count / 4 + 1 {
                spec.feel = .fourOnTheFloor
            }
        }
        if id.contains("bossa") || id.contains("samba") || id.contains("dembow") { spec.feel = .latin }
        if id.contains("ballad") { spec.feel = .brushesBallad }
        if id.contains("twelve-eight") { spec.feel = .shuffle }
        if id.contains("halftime") || id.contains("one-drop") { spec.feel = .halfTime; if preset.genre == .acoustic { spec.kit = .acoustic } }
        if id.contains("shaker") || id.contains("handpan") || id.contains("frame") { spec.feel = .sparse; spec.kit = .percussion }
        if preset.genre == .jazz && preset.swing >= 0.56 && spec.feel != .latin { spec.feel = .swing }
        if preset.kit == .brushes || id.contains("brush") { spec.kit = .brushes }
        return spec
    }

    /// The track builder's groove: the brief's style (or a genre its words name that the builder's
    /// three styles cannot play: "rock", "handpan"), read through the description's words, seeded by
    /// the brief's variation and drum variation, so "New variation" and "Vary drums only" change it.
    public static func trackBuilder(_ brief: TrackBrief, prompt: String, role: Role = .verse) -> GrooveSpec {
        let styled = defaults(for: brief.style, feel: brief.hipHopFeel)
        let reading = Reading(prompt)
        var base = styled
        // A genre the words name plays its groove ("rock", "handpan", "trap"), except the builder's
        // own styles and jazz or acoustic words inside a hip-hop request ("jazzy hip hop").
        if let genre = RecordedKits.genre(in: prompt), ![.boomBap, .lofi, .westCoast, .house].contains(genre),
           !(reading.hipHop && [.jazz, .acoustic].contains(genre)) {
            base = defaults(for: genre)
        }
        var spec = reading.apply(to: base, jazz: brief.style == .jazz)
        // 66: the brief's style profile shapes the groove (London jazz never swings; its kit, density).
        if let profile = brief.styleProfile { spec = profile.groove(spec, words: prompt) }
        spec.role = role
        spec.seed = UInt64(brief.seed &+ brief.drumVariation) &+ StyleHarmony.seed(prompt)
        return spec
    }

    /// The groove a request's words describe on top of `base` (feel, kit, density and energy words,
    /// London or modern jazz, «без свинга»); jazz and acoustic requests never get a boom-bap beat
    /// or a drum machine unless their words ask for hip-hop or a machine.
    public static func reading(_ text: String, base: GrooveSpec) -> GrooveSpec {
        Reading(text).apply(to: base, jazz: false)
    }

    /// What a request's words say about the drums.
    struct Reading {
        var feel: Feel?
        var kit: Kit?
        var density: Double?
        var energy: Double?
        var hipHop = false
        var jazzy = false
        var acoustic = false
        var london = false
        var noBoomBap = false
        var minimal = false
        var liveKit = false
        /// 84: what the words leave out ("no cajon", «без щёток») is not the kit that plays.
        let refusals: InstrumentRequest.Refusals

        init(_ text: String) {
            refusals = InstrumentRequest.Refusals(text)
            let words = RulesBackingComposer.genreWords(text)
            func has(_ key: String) -> Bool { RulesBackingComposer.includes(words, key: key) }
            func any(_ keys: [String]) -> Bool { keys.contains(where: has) }
            // A word after "no", "not", "without", «без», «не» is refused ("no swing", «без свинга»).
            func refused(_ keys: [String]) -> Bool {
                let negations: Set<String> = ["no", "not", "non", "without", "never", "без", "не", "нет", "никакого", "никаких"]
                for key in keys {
                    let parts = RulesBackingComposer.genreWords(key)
                    guard let first = parts.first else { continue }
                    for index in words.indices where words[index] == first || (first.count >= 3 && words[index].hasPrefix(first)) {
                        let tail = Array(words[index...])
                        guard RulesBackingComposer.includes(Array(tail.prefix(parts.count)), key: key) else { continue }
                        if index >= 1, negations.contains(words[index - 1]) { return true }
                        if index >= 2, negations.contains(words[index - 2]) { return true }
                    }
                }
                return false
            }
            func wanted(_ keys: [String]) -> Bool { any(keys) && !refused(keys) }

            let hipHopKeys = ["hip hop", "хип хоп", "хипхоп", "rap", "рэп", "boom bap", "boombap", "бум бэп", "бумбэп", "lofi", "lo fi", "лофи",
                              "лоу фай", "chillhop", "чиллхоп", "trap", "трэп", "треп", "drill", "дрилл"]
            hipHop = wanted(hipHopKeys)
            noBoomBap = refused(["boom bap", "boombap", "бум бэп", "hip hop", "хип хоп"])
            jazzy = any(["jazz", "джаз", "bebop", "бибоп", "fusion", "фьюжн"])
            // 84: "house with an acoustic guitar" is no acoustic song.
            acoustic = ["acoustic", "акуст", "unplugged"].contains { [own = RulesBackingComposer.styleOnly(words)] in RulesBackingComposer.includes(own, key: $0) }
            let straight = any(["straight", "unswung", "even eighths", "ровн"]) || refused(["swing", "свинг", "swung"])
            london = straight || any(["london", "лондон", "uk jazz", "nu jazz", "modern", "современн", "contemporary", "portico", "penguin",
                                       "ecm", "broken", "ломан", "spiritual jazz"])
            minimal = any(["minimal", "минимал", "sparse", "скуп", "sparsely"])

            if wanted(["swing", "свинг", "swung", "big band", "биг бэнд", "bebop", "бибоп"]) && !straight { feel = .swing }
            if any(["shuffle", "шаффл", "шафл"]) { feel = .shuffle }
            if any(["half time", "halftime", "халф тайм", "полутемп"]) { feel = .halfTime }
            if any(["four on the floor", "4 on the floor", "прямая бочка", "прямой бочкой", "прямой бочки"]) { feel = .fourOnTheFloor }
            if any(["ballad", "баллад"]) { feel = .brushesBallad }
            // 84: latin house and latin trap keep the beat of house and trap.
            if !any(["house", "хаус", "techno", "техно", "trap", "трэп"]), wanted(["bossa", "босса", "samba", "самба", "latin", "латин", "salsa", "сальс", "cumbia", "кумби", "reggaeton", "реггетон"]) { feel = .latin }
            if wanted(["afro", "афро", "highlife", "amapiano", "амапиано"]) { feel = .afro }
            if wanted(["boom bap", "boombap", "бум бэп", "бумбэп"]) { feel = .boomBap }
            if any(["broken beat", "broken", "ломан", "breakbeat", "брейкбит", "two step", "2 step"]) { feel = .brokenBeat }
            if feel == nil && jazzy && london && !hipHop { feel = .brokenBeat }

            // 84: "no cajon", "no 909" and «без щёток» chose the very kit they leave out.
            func named(_ keys: [String]) -> Bool { keys.contains { wanted([$0]) } }
            if named(["brush", "щетк", "щеток", "щеточ"]) { kit = .brushes }
            else if named(["808", "tr808"]) { kit = .tr808 }
            else if named(["909", "tr909"]) { kit = .tr909 }
            else if named(["percussion", "перкусс", "cajon", "кахон", "conga", "конг", "bongo", "бонго", "hand drum", "ручн барабан"]) { kit = .percussion }
            else if any(["breakbeat", "брейкбит", "breaks"]) { kit = .breakbeat }

            if any(["busy", "dense", "плотн", "насыщ", "intricate"]) { density = 0.75 }
            if minimal { density = 0.3 }
            if any(["calm", "soft", "quiet", "gentle", "mellow", "relax", "тих", "спокой", "мягк", "нежн", "расслаб"]) { energy = 0.3 }
            if any(["energetic", "driving", "upbeat", "энерг", "драйв", "мощн", "бодр"]) { energy = 0.75 }
            // "acoustic jazz": the jazz kit; "live drums" turns a machine into a kit.
            liveKit = acoustic || any(["live drums", "живые барабаны", "живых барабан", "живые ударн", "живой барабан", "live band"])
        }

        /// Whether the words choose a feel themselves (a feel word, London jazz, a refused boom bap).
        var choosesFeel: Bool { feel != nil || (jazzy && !hipHop) || noBoomBap }

        func apply(to base: GrooveSpec, jazz: Bool) -> GrooveSpec {
            var spec = base
            let jazzFamily = (jazzy || jazz) && !hipHop
            if jazzFamily, feel == nil, ![.swing, .latin, .afro, .brushesBallad].contains(base.feel) {
                spec.feel = london ? .brokenBeat : .swing
            }
            if let feel { spec.feel = feel }
            // 84: a ballad without brushes is no "Brush ballad".
            if spec.feel == .brushesBallad, InstrumentCatalog.entry("kit-brushes").map(refusals.covers) == true { spec.feel = .sparse }
            // Jazz plays a jazz kit (brushes or sticks), not a machine, a break or hand drums alone.
            if jazzFamily, [.swing, .brokenBeat, .straight8, .straight16, .sparse, .halfTime, .shuffle].contains(spec.feel),
               spec.kitFamily != .jazzKit && spec.kitFamily != .brushes {
                spec.kit = .jazzKit
            }
            if let kit { spec.kit = kit }
            // "acoustic", "live drums": a drum kit instead of a machine or a break.
            if liveKit, kit == nil, !jazzFamily, spec.kitFamily.isMachine || spec.kitFamily == .breakbeat { spec.kit = .acoustic }
            if let density { spec.density = density }
            if let energy { spec.energy = energy }
            if minimal, feel == nil, !jazzFamily, base.feel == .straight16 || base.feel == .straight8, (base.kit ?? base.feel.usualKit).isSoft {
                spec.feel = .sparse
            }
            // Jazz and acoustic requests never get a boom-bap backbeat or a machine they did not ask for.
            let softRequest = (jazzFamily || acoustic) && !hipHop
            if softRequest || noBoomBap {
                if spec.feel == .boomBap { spec.feel = jazzFamily || noBoomBap ? .brokenBeat : .straight16 }
                if softRequest, kit == nil, spec.kitFamily.isMachine || spec.kitFamily == .breakbeat { spec.kit = jazzFamily ? .jazzKit : .percussion }
            }
            return spec
        }
    }
}

/// A short picture of a groove: which sixteenths of its first two bars the kick, the snare (clap,
/// rim), the cymbals and the toms play, with the pattern and kit it came from.
public struct GrooveFingerprint: Codable, Equatable, Hashable, Sendable {
    public var pattern: String
    public var kit: String
    public var kick: UInt32
    public var snare: UInt32
    public var cymbal: UInt32
    public var toms: UInt32

    public init(pattern: String = "", kit: String = "", kick: UInt32 = 0, snare: UInt32 = 0, cymbal: UInt32 = 0, toms: UInt32 = 0) {
        self.pattern = pattern; self.kit = kit; self.kick = kick; self.snare = snare; self.cymbal = cymbal; self.toms = toms
    }

    static let snarePads: Set<Int> = [1, 4, 5]
    static let cymbalPads: Set<Int> = [2, 3, 9, 10, 11, 12, 13, 14, 15]
    static let tomPads: Set<Int> = [6, 7, 8]

    /// 0 the same onsets … 1 nothing in common (weighted Jaccard distance: kick 0.35, snare 0.3,
    /// cymbals 0.2, toms 0.15, over the voices either groove plays).
    public func distance(to other: GrooveFingerprint) -> Double {
        var total = 0.0, weights = 0.0
        for (a, b, weight) in [(kick, other.kick, 0.35), (snare, other.snare, 0.3), (cymbal, other.cymbal, 0.2), (toms, other.toms, 0.15)] {
            let union = (a | b).nonzeroBitCount
            guard union > 0 else { continue }
            total += weight * (1 - Double((a & b).nonzeroBitCount) / Double(union))
            weights += weight
        }
        return weights > 0 ? total / weights : 0
    }

    /// The fingerprint of drum hits (pattern ticks; a swung or laid-back hit counts on its step).
    public static func of(_ events: [DrumEvent], pattern: String = "", kit: String = "") -> GrooveFingerprint {
        var print = GrooveFingerprint(pattern: pattern, kit: kit)
        for event in events {
            let step = (event.tick + 24) / 240
            guard (0..<32).contains(step) else { continue }
            let bit = UInt32(1) << UInt32(step)
            if event.pad == 0 { print.kick |= bit }
            else if snarePads.contains(event.pad) { print.snare |= bit }
            else if cymbalPads.contains(event.pad) { print.cymbal |= bit }
            else if tomPads.contains(event.pad) { print.toms |= bit }
        }
        return print
    }

    /// The groove a song's drum track plays: a groove of the library by its pattern, else the
    /// longest pattern with hits. Nil without drums.
    public static func of(project: Project) -> GrooveFingerprint? {
        guard let track = project.tracks.first(where: { $0.role == .drums }) else { return nil }
        let patterns = track.clips.filter { $0.muted != true }.compactMap { clip in project.patterns.first { $0.id == clip.patternID } }.filter { !$0.drums.isEmpty }
        if let template = patterns.compactMap(\.template).first(where: { $0.hasPrefix(GrooveLibrary.templatePrefix) }),
           let (pattern, token) = GrooveLibrary.parse(template: template), let found = GrooveLibrary.pattern(pattern) {
            return GrooveLibrary.fingerprint(found, kit: token)
        }
        guard let longest = patterns.max(by: { $0.length < $1.length }) else { return nil }
        return of(longest.drums, pattern: longest.template ?? "", kit: track.studioSound ?? "")
    }
}

// MARK: - The library

public enum GrooveLibrary {
    /// Whether generators play the library's grooves: on in the app and in tests, off under UI tests
    /// unless `--sound-defaults=59` (`Build59Launch.genreInstruments`, as recorded kits and the style
    /// band), so older UI tests hear the songs they always heard.
    public static var enabled: Bool { Build59Launch.current.genreInstruments }

    /// A groove written for a part.
    public struct Groove: Equatable, Sendable {
        public var spec: GrooveSpec
        public var patternID: String
        /// The feel's English name; the app localizes it.
        public var title: String
        /// The kit it plays: a recorded kit or a synthesized machine.
        public var kit: RecordedKits.Wish
        /// The part's hits (pattern ticks from 0).
        public var events: [DrumEvent]
        public var length: Int
        public var fingerprint: GrooveFingerprint
        /// What the pattern's `template` says: "groove:<pattern>@<kit>".
        public var template: String
    }

    /// A kit a groove plays.
    enum KitChoice: Equatable, Sendable {
        case recorded(String)
        case machine(FactoryDrumKit)
        var token: String {
            switch self {
            case .recorded(let id): id
            case .machine(let kit): "m." + kit.rawValue
            }
        }
        var wish: RecordedKits.Wish {
            switch self {
            case .recorded(let id): .kit(id)
            case .machine(let kit): .machine(kit)
            }
        }
        init?(token: String) {
            if token.hasPrefix("m.") {
                guard let kit = FactoryDrumKit(rawValue: String(token.dropFirst(2))) else { return nil }
                self = .machine(kit)
            } else if let id = RecordedKits.valid(token) {
                self = .recorded(id)
            } else { return nil }
        }
    }

    /// One groove: its lanes (pad, steps; 16 steps a bar, or 12 for triplet eighths, one or two
    /// bars), its swing, the kit families it suits (nil: any), lanes a chorus adds, and its own bridge.
    struct Figure: Sendable {
        let id: String
        let feel: GrooveSpec.Feel
        let lanes: [(Int, String)]
        var swing = 0.5
        var sixteenthSwing = 0.5
        var kits: Set<GrooveSpec.Kit>?
        var lift: [(Int, String)] = []
        var bridge: [(Int, String)]?
    }

    static let templatePrefix = "groove:"

    // MARK: Choosing

    /// The groove for `spec` over `bars` bars.
    public static func groove(_ spec: GrooveSpec, bars: Int, machines: Bool = true) -> Groove {
        let (pattern, kit) = choose(spec, machines: machines)
        return groove(spec, pattern: pattern, kit: kit, bars: bars)
    }

    static func groove(_ spec: GrooveSpec, pattern: Figure, kit: KitChoice, bars: Int) -> Groove {
        let soft = spec.kitFamily.isSoft || kitIsSoft(kit)
        let events = render(pattern, spec: spec, bars: max(1, bars), soft: soft, machine: isMachine(kit))
        return Groove(spec: spec, patternID: pattern.id, title: spec.feel.title, kit: kit.wish, events: events, length: max(1, bars) * barTicks,
                      fingerprint: fingerprint(pattern, kit: kit.token), template: templatePrefix + pattern.id + "@" + kit.token)
    }

    /// The kit `spec`'s groove plays (the track builder puts it on the drums).
    public static func wish(for spec: GrooveSpec, machines: Bool = true) -> RecordedKits.Wish {
        choose(spec, machines: machines).kit.wish
    }

    /// The pattern and kit for `spec`: the patterns of its feel that suit its kit family, each with
    /// each kit of the family, walked by the seed so that the next seed always plays another
    /// pattern and every kit comes round; never the groove `avoid` names (or one nearly the same on
    /// the same kit).
    static func choose(_ spec: GrooveSpec, machines: Bool = true) -> (pattern: Figure, kit: KitChoice) {
        let family = spec.kitFamily
        let ofFeel = library.filter { $0.feel == spec.feel }
        let suited = ofFeel.filter { $0.kits?.contains(family) ?? true }
        let patterns = suited.isEmpty ? ofFeel : suited
        let kits = kitChoices(family, feel: spec.feel, machines: machines)
        let count = patterns.count * kits.count
        let salt = UInt64(GrooveSpec.Feel.allCases.firstIndex(of: spec.feel) ?? 0) &* 7919 &+ UInt64(GrooveSpec.Kit.allCases.firstIndex(of: family) ?? 0) &* 104_729
        let start = Int((spec.seed &+ salt) % UInt64(count))
        func pick(_ index: Int) -> (Figure, KitChoice) {
            let p = index % patterns.count, row = index / patterns.count
            return (patterns[p], kits[(row + p) % kits.count])
        }
        for attempt in 0..<count {
            let (pattern, kit) = pick((start + attempt) % count)
            guard let avoid = spec.avoid else { return (pattern, kit) }
            let print = fingerprint(pattern, kit: kit.token)
            let repeats = pattern.id == avoid.pattern && (patterns.count > 1 || kit.token == avoid.kit)
            let alike = print.distance(to: avoid) < 0.25 && kit.token == avoid.kit
            if !repeats && !alike { return (pattern, kit) }
        }
        return pick(start)
    }

    /// The kits a family is played on, from the catalog's recorded kits and the synthesized machines.
    static func kitChoices(_ family: GrooveSpec.Kit, feel: GrooveSpec.Feel, machines: Bool) -> [KitChoice] {
        var choices: [KitChoice]
        switch family {
        case .acoustic: choices = [.recorded("kit-studio"), .recorded("kit-rock")]
        case .brushes: choices = [.recorded("kit-brushes"), .machine(.brushes)]
        case .jazzKit: choices = [.recorded("kit-brushes"), .recorded("kit-studio")]
        case .tr808: choices = feel == .boomBap ? [.machine(.coast), .machine(.classic808), .machine(.trap808)] : [.machine(.classic808), .machine(.trap808), .machine(.drill)]
        case .tr909: choices = [.machine(.punch909), .machine(.house), .machine(.techno)]
        case .breakbeat:
            choices = [.recorded("kit-lofi"), .machine(.boomBap), .machine(.dusty)]
            if feel == .brokenBeat { choices.append(.machine(.jungle)) }
        case .percussion:
            choices = [.recorded("kit-cajon"), .recorded("kit-hand-percussion")]
            if feel == .afro { choices.append(.recorded("kit-african")) }
        }
        // Only kits the catalog has; a machine only where the generator can bring its pads.
        choices = choices.filter { if case .recorded(let id) = $0 { return RecordedKits.valid(id) != nil }; return true }
        let recorded = choices.filter { if case .recorded = $0 { return true }; return false }
        if family == .brushes, !recorded.isEmpty { choices = recorded }
        if !machines, !recorded.isEmpty { choices = recorded }
        return choices.isEmpty ? [.machine(.pocket)] : choices
    }

    static func kitIsSoft(_ kit: KitChoice) -> Bool {
        switch kit {
        case .recorded(let id): id == "kit-brushes" || id == "kit-cajon" || id == "kit-hand-percussion" || id == "kit-african"
        case .machine(let machine): machine == .brushes
        }
    }

    static func isMachine(_ kit: KitChoice) -> Bool {
        if case .machine(let machine) = kit { return machine != .brushes }
        return false
    }

    static func pattern(_ id: String) -> Figure? { library.first { $0.id == id } }

    /// The pattern and kit token a groove template names.
    static func parse(template: String) -> (pattern: String, kit: String)? {
        guard template.hasPrefix(templatePrefix) else { return nil }
        let body = template.dropFirst(templatePrefix.count)
        guard let at = body.firstIndex(of: "@") else { return (String(body), "") }
        return (String(body[..<at]), String(body[body.index(after: at)...]))
    }

    /// The synthesized machine a groove template plays, nil for a recorded kit or another template.
    public static func machine(template: String) -> FactoryDrumKit? {
        guard let (_, token) = parse(template: template), case .machine(let kit)? = KitChoice(token: token) else { return nil }
        return kit
    }

    /// The feel's English name of a groove template ("Broken beat"), nil for another template.
    public static func title(template: String) -> String? {
        parse(template: template).flatMap { pattern($0.pattern) }?.feel.title
    }

    /// The feel's name of a groove template in the app's language, nil for another template.
    public static func localizedTitle(template: String) -> String? {
        parse(template: template).flatMap { pattern($0.pattern) }?.feel.localizedTitle
    }

    /// A part's beat name in the app's language: a groove's feel ("Broken beat", from the
    /// `WholeSong` table) or a ready beat's title.
    public static func localizedBeat(_ title: String) -> String {
        GrooveSpec.Feel.allCases.first { $0.title == title }?.localizedTitle ?? NSLocalizedString(title, comment: "Beat")
    }

    /// The feel of the groove the drum track plays at `tick` (nil when it plays none of the library's).
    public static func feel(at tick: Int, in project: Project) -> GrooveSpec.Feel? {
        guard let track = project.tracks.first(where: { $0.role == .drums }) else { return nil }
        for clip in track.clips where clip.muted != true && clip.start <= tick && tick < clip.start + clip.length {
            guard let template = project.patterns.first(where: { $0.id == clip.patternID })?.template,
                  let (id, _) = parse(template: template), let found = pattern(id) else { continue }
            return found.feel
        }
        return nil
    }

    /// The fingerprint of a pattern's own lanes (its verse) on a kit.
    static func fingerprint(_ pattern: Figure, kit: String) -> GrooveFingerprint {
        var events: [DrumEvent] = []
        for (pad, text) in pattern.lanes {
            let steps = Array(BeatPreset.clean(text))
            let triplet = steps.count % 12 == 0 && steps.count % 16 != 0
            let perBar = triplet ? 12 : 16
            for bar in 0..<2 {
                let offset = (bar % max(1, steps.count / perBar)) * perBar
                for step in 0..<perBar where offset + step < steps.count && steps[offset + step] != "." {
                    events.append(DrumEvent(tick: bar * barTicks + step * (triplet ? 320 : 240), pad: pad))
                }
            }
        }
        return GrooveFingerprint.of(events, pattern: pattern.id, kit: kit)
    }

    // MARK: Rendering

    struct Hit { var tick: Int; var pad: Int; var velocity: Int; var ratchet: Int?; var step: Int; var triplet: Bool }

    static let cymbalPads: Set<Int> = [2, 3, 10, 11, 12, 13, 14, 15]
    static let tomPads: Set<Int> = [6, 7, 8]

    static func baseVelocity(pad: Int, _ mark: Character) -> Int {
        let level = mark == "X" ? 0 : mark == "o" ? 2 : 1
        let table: [Int]
        switch pad {
        case 0: table = [116, 100, 62]
        case 1: table = [112, 96, 36]
        case 4: table = [108, 94, 56]
        case 5: table = [100, 84, 50]
        case 6, 7, 8: table = [108, 90, 58]
        case 9: table = [110, 104, 80]
        case 10, 15: table = [96, 82, 62]
        case 12, 13: table = [100, 84, 58]
        default: table = [98, 80, 56]
        }
        return table[level]
    }

    /// The lanes a part plays: the verse's, a chorus's lift added, the bridge's own or a tom or
    /// half-time version, an intro without the backbeat.
    static func lanes(_ pattern: Figure, role: GrooveSpec.Role) -> [(Int, String)] {
        switch role {
        case .chorus: return pattern.lanes + pattern.lift
        case .bridge: return pattern.bridge ?? genericBridge(pattern)
        default: return pattern.lanes
        }
    }

    /// A bridge for a groove without its own: toms under a quarter ride for the straight, broken and
    /// hand-drum feels; a two-feel for swing; half-time for the others; a breakdown on the floor.
    static func genericBridge(_ pattern: Figure) -> [(Int, String)] {
        let kicks = pattern.lanes.filter { $0.0 == 0 }
        switch pattern.feel {
        case .brokenBeat, .afro, .latin, .straight8, .straight16, .sparse, .brushesBallad:
            return kicks + [(10, "x...x...x...x..."), (6, "x..x......x..x.."), (7, "......x.......x."), (5, "........o.......")]
        case .swing:
            return [(10, "x...x...x...x..."), (0, "o.......o......."), (2, "....x.......x..."), (1, "..........o.....|......o.......o.")]
        case .fourOnTheFloor:
            return pattern.lanes.filter { $0.0 != 0 } + [(0, "X...............|........x.......")]
        case .shuffle, .boomBap, .halfTime:
            return pattern.lanes.map { pad, text in
                var steps = Array(BeatPreset.clean(text))
                let triplet = steps.count % 12 == 0 && steps.count % 16 != 0
                let perBar = triplet ? 12 : 16
                let backbeats = triplet ? [3, 9] : [4, 12], middle = triplet ? 6 : 8
                for bar in 0..<max(1, steps.count / perBar) {
                    let base = bar * perBar
                    if pad == 1 || pad == 4 {
                        for beat in backbeats where base + beat < steps.count && steps[base + beat] != "o" { steps[base + beat] = "." }
                        if base + middle < steps.count { steps[base + middle] = "X" }
                    }
                    if pad == 0 {
                        for step in 0..<perBar where (triplet ? (step >= 3 && step < 6) || step >= 9 : (step >= 4 && step < 8) || step >= 12) && base + step < steps.count { steps[base + step] = "." }
                    }
                }
                return (pad, String(steps))
            }
        }
    }

    static func render(_ pattern: Figure, spec: GrooveSpec, bars: Int, soft: Bool, machine: Bool) -> [DrumEvent] {
        let dice = FeelDice(base: spec.seed ^ StyleHarmony.seed(pattern.id))
        let role = spec.role
        let lanes = lanes(pattern, role: role)
        let hasRide = lanes.contains { $0.0 == 10 }
        let length = bars * barTicks
        let energyScale = 0.8 + 0.4 * min(1, max(0, spec.energy))
        let roleOffset: Int = switch role { case .intro: -12; case .verse: -3; case .chorus: 6; case .bridge: -6; case .outro: -8 }
        let looseness = machine ? 0 : spec.feel.looseness
        let softFeel = spec.feel.isSoft || soft
        var events: [DrumEvent] = []

        for bar in 0..<bars {
            let last = bar == bars - 1
            var hits: [Hit] = []
            for (pad, text) in lanes {
                let steps = Array(BeatPreset.clean(text))
                guard !steps.isEmpty else { continue }
                let triplet = steps.count % 12 == 0 && steps.count % 16 != 0
                let perBar = triplet ? 12 : 16
                let offset = (bar % max(1, steps.count / perBar)) * perBar
                for step in 0..<perBar where offset + step < steps.count {
                    let mark = steps[offset + step]
                    guard mark != "." else { continue }
                    let ratchet = Int(String(mark)).flatMap { (2...4).contains($0) ? $0 : nil }
                    let velocity = baseVelocity(pad: pad, ratchet == nil ? mark : "x")
                    hits.append(Hit(tick: step * (triplet ? 320 : 240), pad: pad, velocity: velocity, ratchet: ratchet, step: step, triplet: triplet))
                }
            }
            func ghost(_ hit: Hit) -> Bool { [1, 4, 5].contains(hit.pad) && hit.velocity <= 56 }
            func offSixteenth(_ hit: Hit) -> Bool { !hit.triplet && hit.step % 2 == 1 }
            func backbeat(_ hit: Hit) -> Bool { hit.triplet ? hit.step == 3 || hit.step == 9 : hit.step == 4 || hit.step == 12 }

            // Density: fewer ghosts and odd sixteenths when sparse, seeded ghosts when busy.
            if spec.density < 0.35 { hits.removeAll { ghost($0) || (cymbalPads.contains($0.pad) && offSixteenth($0) && $0.pad != 12 && $0.pad != 13) } }
            if spec.density > 0.7, role != .intro {
                let taken = Set(hits.filter { [1, 4, 5].contains($0.pad) && !$0.triplet }.map(\.step))
                let free = [3, 7, 9, 11, 15].filter { !taken.contains($0) }
                    .sorted { dice.unit(tick: bar * barTicks + $0, pitch: 38, salt: 11) < dice.unit(tick: bar * barTicks + $1, pitch: 38, salt: 11) }
                for step in free.prefix(2) { hits.append(Hit(tick: step * 240, pad: 1, velocity: 32 + Int(dice.unit(tick: bar, pitch: step, salt: 12) * 10), step: step, triplet: false)) }
            }

            switch role {
            case .intro:
                hits.removeAll { $0.pad == 1 || $0.pad == 4 || tomPads.contains($0.pad) || ($0.pad == 0 && $0.step != 0) }
                for index in hits.indices where cymbalPads.contains(hits[index].pad) { hits[index].velocity -= 16 }
            case .chorus:
                // Opened up: the hats move to the ride on a soft or jazz feel, open on the off-beats elsewhere.
                for index in hits.indices where hits[index].pad == 2 {
                    let busy = lanes.filter { $0.0 == 2 }.map { BeatPreset.clean($0.1).filter { $0 != "." }.count }.max() ?? 0
                    if softFeel { if !hasRide && busy > 4 { hits[index].pad = 10 } }
                    else if !hits[index].triplet && (hits[index].step == 6 || hits[index].step == 14) { hits[index].pad = 3 }
                }
                if bar % 8 == 0 {
                    hits.removeAll { $0.pad == 3 && $0.step == 0 }
                    hits.append(Hit(tick: 0, pad: 9, velocity: softFeel ? 92 : 110, step: 0, triplet: false))
                    if !hits.contains(where: { $0.pad == 0 && $0.tick == 0 }) { hits.append(Hit(tick: 0, pad: 0, velocity: 104, step: 0, triplet: false)) }
                }
            case .outro:
                hits.removeAll { ghost($0) || (cymbalPads.contains($0.pad) && offSixteenth($0)) }
                if last && bars > 1 {
                    hits = [Hit(tick: 0, pad: 0, velocity: 100, step: 0, triplet: false), Hit(tick: 0, pad: 9, velocity: softFeel ? 88 : 104, step: 0, triplet: false)]
                }
            case .verse, .bridge: break
            }

            // A phrase turns at its fourth bar; a pickup leads into the next eight.
            let endsPart = last && (role == .outro || role == .intro)
            if bar % 4 == 3 && !endsPart && bars > 1 && role != .intro {
                turn(&hits, variant: Int(dice.unit(tick: bar, pitch: 0, salt: 31) * 4), feel: spec.feel, softFeel: softFeel)
            }
            if bar % 8 == 7 && !last && role != .intro {
                hits.removeAll { $0.tick >= 3 * ppq && $0.pad != 0 && $0.pad != 9 }
                for (tick, pad, velocity) in fill(.snare, feel: spec.feel, start: 3 * ppq, end: barTicks) ?? classicSnare(start: 3 * ppq, end: barTicks) {
                    hits.append(Hit(tick: tick, pad: pad, velocity: velocity - 10, step: tick / 240, triplet: false))
                }
            }

            // Swing, a laid-back backbeat and loose cymbals; the velocity contour.
            let eighthSwing = Int(((pattern.swing - 0.5) * 960).rounded())
            let sixteenthSwing = Int(((pattern.sixteenthSwing - 0.5) * 480).rounded())
            for hit in hits {
                var tick = hit.tick
                if !hit.triplet && hit.tick % 240 == 0 {
                    if hit.step % 4 == 2 { tick += eighthSwing }
                    if hit.step % 2 == 1 { tick += sixteenthSwing }
                }
                let absolute = bar * barTicks + tick
                if looseness > 0 && hit.pad != 0 && hit.pad != 9 {
                    let unit = dice.unit(tick: absolute, pitch: hit.pad, salt: 41)
                    let signed = dice.signed(tick: absolute, pitch: hit.pad, salt: 42)
                    if [1, 4, 5].contains(hit.pad) { tick += 2 + Int(unit * Double(looseness)) }
                    else if cymbalPads.contains(hit.pad) { tick += Int((signed * Double(looseness) * 0.6).rounded()) }
                    else { tick += Int((signed * Double(looseness) * 0.5).rounded()) }
                }
                var velocity = hit.velocity
                if cymbalPads.contains(hit.pad) {
                    if hit.triplet { velocity += hit.step % 3 == 0 ? 6 : -6 }
                    else if hit.step % 4 == 0 { velocity += 6 } else if hit.step % 2 == 1 { velocity -= 10 }
                }
                velocity = Int((Double(velocity) * energyScale).rounded()) + roleOffset
                velocity += Int((dice.signed(tick: absolute, pitch: hit.pad, salt: 7) * 4).rounded())
                if soft {
                    if (hit.pad == 1 || hit.pad == 4) && backbeat(hit) { velocity = min(velocity, 70) }
                    if hit.pad == 0 { velocity -= 8 }
                }
                let at = min(length - 1, max(0, bar * barTicks + tick))
                var event = DrumEvent(tick: at, pad: hit.pad, velocity: min(127, max(1, velocity)))
                event.ratchet = hit.ratchet
                events.append(event)
            }
        }
        // One hit per pad and tick (the louder).
        var seen: [Int: Int] = [:]
        var result: [DrumEvent] = []
        for event in events.sorted(by: { ($0.tick, $0.pad, -$0.velocity) < ($1.tick, $1.pad, -$1.velocity) }) {
            let key = event.tick * 16 + event.pad
            if seen[key] != nil { continue }
            seen[key] = result.count
            result.append(event)
        }
        return result
    }

    /// The fourth bar of a phrase answers the first three: a pushed kick, two ghost notes, an open
    /// hat (a ride accent on a soft feel), or a kick moved later.
    static func turn(_ hits: inout [Hit], variant: Int, feel: GrooveSpec.Feel, softFeel: Bool) {
        let triplet = hits.contains { $0.triplet } && !hits.contains { !$0.triplet }
        guard !triplet else {
            hits.append(Hit(tick: 11 * 320, pad: 1, velocity: 40, step: 11, triplet: true))
            return
        }
        switch variant {
        case 0:
            if !hits.contains(where: { $0.pad == 0 && $0.step >= 13 }) { hits.append(Hit(tick: 14 * 240, pad: 0, velocity: 88, step: 14, triplet: false)) }
        case 1:
            for step in [13, 15] where !hits.contains(where: { [1, 4, 5].contains($0.pad) && $0.step == step }) {
                hits.append(Hit(tick: step * 240, pad: 1, velocity: 40, step: step, triplet: false))
            }
        case 2:
            hits.removeAll { $0.pad == 2 && $0.step == 14 }
            hits.append(Hit(tick: 14 * 240, pad: softFeel ? 10 : 3, velocity: softFeel ? 96 : 86, step: 14, triplet: false))
        default:
            if feel == .fourOnTheFloor {
                if !hits.contains(where: { $0.pad == 0 && $0.step == 15 }) { hits.append(Hit(tick: 15 * 240, pad: 0, velocity: 76, step: 15, triplet: false)) }
            } else if let kick = hits.firstIndex(where: { $0.pad == 0 && $0.step >= 9 && $0.step <= 10 }) {
                hits[kick].step = 11; hits[kick].tick = 11 * 240
            } else {
                hits.append(Hit(tick: 10 * 240, pad: 0, velocity: 90, step: 10, triplet: false))
            }
        }
    }

    // MARK: Fills

    static func classicSnare(start: Int, end: Int) -> [(Int, Int, Int)] {
        stride(from: start, to: end, by: 240).map { ($0, 1, 70 + 40 * ($0 - start) / max(1, end - start)) }
    }

    /// A transition's fill in the groove's feel over [start, end): triplet snare and toms, a brush
    /// swell and a ride swell on the soft feels; syncopated snare, rim and kick and a 3-3-2 tom
    /// ostinato on a broken beat; a snare build over the kick on the floor; hat rolls on half-time;
    /// a chopped kick and snare on boom bap; bongo-like toms on the Latin and Afro feels. Nil keeps
    /// the classic fill (straight eighths and sixteenths).
    public static func fill(_ kind: SectionTransition.Fill, feel: GrooveSpec.Feel, start: Int, end: Int) -> [(tick: Int, pad: Int, velocity: Int)]? {
        let span = max(1, end - start)
        var hits: [(tick: Int, pad: Int, velocity: Int)] = []
        func ramp(_ tick: Int, _ from: Int, _ to: Int) -> Int { from + (to - from) * (tick - start) / span }
        func add(_ tick: Int, _ pad: Int, _ velocity: Int) { if tick >= start && tick < end { hits.append((tick, pad, min(127, max(1, velocity)))) } }
        let sixteenths = Array(stride(from: start, to: end, by: 240))
        switch feel {
        case .straight8, .straight16:
            return nil
        case .swing, .brushesBallad, .sparse, .shuffle:
            let lift = feel == .shuffle ? 12 : 0
            let triplets = Array(stride(from: start, to: end, by: 320))
            switch kind {
            case .snare:
                for tick in triplets { add(tick, 1, ramp(tick, 46, 84) + lift) }
            case .toms:
                for (index, tick) in triplets.enumerated() { add(tick, [8, 7, 6][min(2, index * 3 / max(1, triplets.count))], ramp(tick, 58, 92) + lift) }
            case .roll:
                for tick in stride(from: start, to: end, by: 120) { add(tick, 1, ramp(tick, 26, 78) + lift) }
            case .riser:
                for tick in triplets { add(tick, 10, ramp(tick, 40, 100)) }
            }
            if let lastBeat = triplets.last, kind != .riser { add(lastBeat, 0, 70 + lift) }
        case .brokenBeat:
            switch kind {
            case .snare:
                let shape: [Int?] = [1, nil, 0, 1, nil, 0, 5, 1]
                for (index, tick) in sixteenths.enumerated() { if let pad = shape[index % 8] { add(tick, pad, ramp(tick, 64, 108) - (pad == 5 ? 10 : 0)) } }
            case .toms:
                let pads = [8, 7, 6]
                for (index, tick) in sixteenths.enumerated() {
                    let position = index % 8
                    if [0, 3, 6].contains(position) { add(tick, pads[min(2, index * 3 / max(1, sixteenths.count))], ramp(tick, 84, 112)) }
                    else if position == 2 || position == 5 { add(tick, 0, 86) }
                    else { add(tick, 1, 34) }
                }
            case .roll:
                for (index, tick) in sixteenths.enumerated() { add(tick, 1, [0, 3, 6].contains(index % 8) ? ramp(tick, 90, 116) : ramp(tick, 34, 60)) }
            case .riser:
                for (index, tick) in sixteenths.enumerated() { add(tick, [0, 3, 6].contains(index % 8) ? 15 : 10, ramp(tick, 40, 104)) }
            }
        case .fourOnTheFloor:
            for tick in stride(from: start, to: end, by: ppq) { add(tick, 0, 112) }
            switch kind {
            case .snare:
                let half = start + span / 2
                for tick in stride(from: start, to: half, by: 480) { add(tick, 1, ramp(tick, 60, 110)) }
                for tick in stride(from: half, to: end, by: 240) { add(tick, 1, ramp(tick, 60, 112)) }
            case .toms:
                for (index, tick) in sixteenths.enumerated() { add(tick, [8, 7, 6][min(2, index * 3 / max(1, sixteenths.count))], ramp(tick, 84, 114)) }
            case .roll:
                var tick = start, gap = 480
                while tick < end { add(tick, 1, ramp(tick, 60, 120)); gap = max(60, gap * 3 / 4); tick += gap }
            case .riser:
                for tick in stride(from: start, to: end, by: 120) { add(tick, (tick - start) % 480 == 240 ? 3 : 2, ramp(tick, 30, 112)) }
            }
        case .halfTime:
            switch kind {
            case .snare:
                for tick in sixteenths { add(tick, 1, ramp(tick, 70, 112)) }
                if end - 240 > start { for tick in stride(from: end - 240, to: end, by: 80) { add(tick, 1, 100) } }
            case .toms:
                for (index, tick) in stride(from: start, to: end, by: 160).enumerated() { add(tick, [8, 7, 6][min(2, index * 3 / max(1, span / 160))], ramp(tick, 88, 116)) }
            case .roll, .riser:
                for tick in stride(from: start, to: end, by: 120) { add(tick, 2, ramp(tick, 50, 108)) }
                if end - ppq / 2 > start { for tick in stride(from: end - ppq / 2, to: end, by: 80) { add(tick, 2, 110) } }
            }
        case .boomBap:
            switch kind {
            case .snare:
                let shape: [Int?] = [0, nil, 1, nil, 0, 0, 1, nil]
                for (index, tick) in sixteenths.enumerated() { if let pad = shape[index % 8] { add(tick, pad, ramp(tick, 84, 112)) } }
            case .toms:
                let shape = [0, 8, 7, 0, 6, 1, 6, 0]
                for (index, tick) in sixteenths.enumerated() { add(tick, shape[index % 8], ramp(tick, 84, 110)) }
            case .roll:
                for tick in sixteenths { add(tick, 1, ramp(tick, 64, 112)) }
            case .riser:
                for tick in stride(from: start, to: end, by: 120) { add(tick, 2, ramp(tick, 40, 100)) }
            }
        case .latin, .afro:
            switch kind {
            case .snare:
                let shape = [5, 8, 8, 7, 5, 8, 7, 6]
                for (index, tick) in sixteenths.enumerated() { add(tick, shape[index % 8], ramp(tick, 70, 108)) }
            case .toms:
                let shape = [8, 8, 7, 8, 7, 7, 6, 6]
                for (index, tick) in sixteenths.enumerated() { add(tick, shape[index % 8], index % 3 == 0 ? ramp(tick, 92, 116) : ramp(tick, 62, 90)) }
            case .roll:
                for (index, tick) in stride(from: start, to: end, by: 120).enumerated() { add(tick, index % 2 == 0 ? 8 : 7, ramp(tick, 50, 104)) }
            case .riser:
                for tick in stride(from: start, to: end, by: 120) { add(tick, 14, ramp(tick, 36, 104)) }
                add(end - 240, 12, 100)
            }
        }
        return hits.sorted { ($0.tick, $0.pad) < ($1.tick, $1.pad) }
    }

    // MARK: Transitions

    /// The transitions a generated song with drums gets where its parts have none, in the groove's
    /// feel: out of the intro, into each chorus (a fill and a crash), into a bridge, into the outro,
    /// and a short fill between repeated parts. `roles` overrides the parts' names.
    public static func transitions(for project: Project, feel: GrooveSpec.Feel, seed: UInt64 = 0, roles: [GrooveSpec.Role]? = nil) -> [(sectionID: UUID, transition: SectionTransition)] {
        var result: [(UUID, SectionTransition)] = []
        let sections = project.sections
        for (index, section) in sections.enumerated() where index + 1 < sections.count && section.transition == nil {
            let here = roles.flatMap { index < $0.count ? $0[index] : nil } ?? GrooveSpec.Role(section: section.name)
            let next = roles.flatMap { index + 1 < $0.count ? $0[index + 1] : nil } ?? GrooveSpec.Role(section: sections[index + 1].name)
            let beats = max(1, section.length / ppq)
            let alternate = (seed &+ UInt64(index)) % 2 == 0
            var transition: SectionTransition
            let family: Int = switch feel {
            case .swing, .brushesBallad, .sparse: 0
            case .brokenBeat, .afro, .latin: 1
            case .fourOnTheFloor: 2
            case .halfTime, .boomBap: 3
            case .straight8, .straight16, .shuffle: 4
            }
            switch (here, next) {
            case (.intro, _):
                transition = [SectionTransition(fill: .roll, beats: 2, crash: true), SectionTransition(fill: .toms, beats: 1, crash: true),
                              SectionTransition(fill: .riser, beats: 4, crash: true, sweep: .up), SectionTransition(fill: .riser, beats: 2, crash: true),
                              SectionTransition(fill: .toms, beats: 1, crash: true)][family]
            case (_, .chorus):
                transition = [SectionTransition(fill: .snare, beats: 2, crash: true), SectionTransition(fill: .toms, beats: 2, crash: true),
                              SectionTransition(fill: .roll, beats: 4, crash: true, sweep: .up), SectionTransition(fill: alternate ? .snare : .riser, beats: 2, crash: true),
                              SectionTransition(fill: .snare, beats: 2, crash: true)][family]
            case (_, .bridge):
                transition = [SectionTransition(fill: .toms, beats: 2), SectionTransition(fill: .toms, beats: 2),
                              SectionTransition(beats: 2, stop: .drums, sweep: .down), SectionTransition(beats: 1, stop: .all),
                              SectionTransition(beats: 2, stop: .band)][family]
            case (_, .outro):
                transition = [SectionTransition(fill: .roll, beats: 2, crash: true), SectionTransition(fill: .toms, beats: 2, crash: true),
                              SectionTransition(fill: .roll, beats: 2, crash: true, sweep: .down), SectionTransition(beats: 2, stop: .drums, sweep: .down),
                              SectionTransition(fill: .toms, beats: 2, crash: true)][family]
            default:
                let fill: SectionTransition.Fill = family == 1 || family == 4 ? (alternate ? .toms : .snare) : (alternate ? .snare : .toms)
                transition = SectionTransition(fill: fill, beats: 1, crash: family == 2 ? true : nil)
            }
            transition.beats = min(transition.window, beats)
            result.append((section.id, transition))
        }
        return result
    }

    /// Adds `transitions(for:)` to a song that plays drums. Returns how many were added.
    @discardableResult
    public static func ensureTransitions(in project: inout Project, feel: GrooveSpec.Feel, seed: UInt64 = 0, roles: [GrooveSpec.Role]? = nil) -> Int {
        guard RecordedKits.hasDrums(project) else { return 0 }
        let picks = transitions(for: project, feel: feel, seed: seed, roles: roles)
        for (id, transition) in picks {
            guard let index = project.sections.firstIndex(where: { $0.id == id }) else { continue }
            project.sections[index].transition = transition
        }
        return picks.count
    }
}

// MARK: - The backing composer's grooves

/// The grooves of one backing (`ClaudeBacking.candidate`): the plan's ready beat chooses each
/// part's feel unless the request's words say otherwise (jazz or acoustic words never get a hip-hop
/// beat), one pattern and one kit for the song, seeded by the words and the variation, avoiding the
/// groove the song played before. Nil when the library is off (`GrooveLibrary.enabled`).
public struct GrooveBacking: Sendable {
    let words: String
    let reading: GrooveSpec.Reading
    let seed: UInt64
    let avoid: GrooveFingerprint?
    let variation: Int
    let newForm: Bool
    /// A kit the plan or the words name.
    let named: RecordedKits.Wish?
    /// The style band's own kit, when nothing else names one.
    let bandKit: String?
    var chosen: GrooveLibrary.KitChoice?
    var firstFeel: GrooveSpec.Feel?
    var patternFor: [GrooveSpec.Feel: GrooveLibrary.Figure] = [:]
    /// 66: the backing's style profile, which shapes each part's groove (`MusicStyleProfile.groove`).
    let profile: MusicStyleProfile?

    public init?(plan: BackingPlan, brief: BackingBrief, words: String, lineup: StyleBand.Lineup, project: Project, profile: MusicStyleProfile? = nil) {
        guard GrooveLibrary.enabled else { return nil }
        self.words = words
        self.profile = profile
        reading = GrooveSpec.Reading(words)
        seed = StyleHarmony.seed(words) &+ UInt64(max(0, brief.variation))
        avoid = GrooveFingerprint.of(project: project)
        variation = max(0, brief.variation)
        newForm = brief.form == .free
        // 84: a kit the words leave out is not named by an answer either.
        let planned = RecordedKits.planWish(plan.instruments?.drums).flatMap { [refusals = reading.refusals] wish -> RecordedKits.Wish? in
            if case .kit(let id) = wish, InstrumentCatalog.entry(id).map(refusals.covers) == true { nil } else { wish }
        }
        let asked = RecordedKits.planWish(InstrumentRequest.plan(words)?.drums) ?? RecordedKits.soundWish(in: words)
        named = planned ?? asked
        let band = lineup.band.flatMap { band in band.kit.flatMap(RecordedKits.valid) }
        bandKit = named == nil && lineup.instruments.drums.flatMap(RecordedKits.valid) == band ? band : nil
    }

    /// The spec of a part: the ready beat's feel, or the words' when they choose one or ask for jazz
    /// or an acoustic sound the beat does not play.
    func spec(_ preset: BeatPreset, part: BackingPlan.Part, section: Section) -> GrooveSpec {
        let fromBeat = GrooveSpec.defaults(for: preset)
        let soft = (reading.jazzy || reading.acoustic) && !reading.hipHop
        let wordsGenre = RecordedKits.genre(in: words)
        var spec: GrooveSpec
        if reading.choosesFeel || (soft && ![.jazz, .acoustic].contains(preset.genre)) || (reading.jazzy && !reading.hipHop && preset.genre != .jazz) {
            let base = wordsGenre.map(GrooveSpec.defaults(for:)) ?? fromBeat
            spec = reading.apply(to: base, jazz: false)
        } else {
            spec = reading.apply(to: fromBeat, jazz: false)
            if reading.feel == nil { spec.feel = soft && spec.feel == .boomBap ? .brokenBeat : spec.feel }
        }
        if let profile { spec = profile.groove(spec, words: words) }
        switch SectionEnergy(rawValue: part.energy) {
        case .calm?: spec.energy = min(spec.energy, 0.35)
        case .dense?: spec.energy = max(spec.energy, 0.7)
        default: break
        }
        spec.role = GrooveSpec.Role(section: section.name)
        spec.seed = seed
        spec.avoid = avoid
        return spec
    }

    /// Writes the part's groove on the drums (the part keeps the plan's ready beat as its rhythm)
    /// and puts the song's kit on. Returns the beat's name for the change list.
    public mutating func place(_ preset: BeatPreset, part: BackingPlan.Part, section: Section, in project: inout Project) throws -> String {
        guard project.tracks[1].locked != true else { throw BackingEditor.BackingError.drumsLocked }
        let spec = spec(preset, part: part, section: section)
        let picked = GrooveLibrary.choose(spec, machines: false)
        let pattern = patternFor[spec.feel] ?? picked.pattern
        patternFor[spec.feel] = pattern
        let kit = chosen ?? kit(for: spec, groove: picked.kit, preset: preset)
        chosen = kit
        if firstFeel == nil { firstFeel = spec.feel }
        let groove = GrooveLibrary.groove(spec, pattern: pattern, kit: kit, bars: max(1, section.length / barTicks))
        var drums = Pattern(length: groove.length)
        drums.drums = groove.events
        drums.template = groove.template
        BeatMachine.place(drums, on: 1, section: section, in: &project)
        try BackingEditor.update([section.id], in: &project) { $0.rhythm = preset.id }
        if case .recorded(let id) = kit { RecordedKits.apply(id, to: &project, fitting: [drums.id]) }
        else { RecordedKits.fit(&project, patterns: [drums.id]) }
        project.removeUnusedPatterns()
        return groove.title
    }

    /// The song's kit: the one the plan or the words name; the style band's own on a first take and
    /// the family's others on later takes; else the groove's. A backing cannot bring a machine's
    /// pads, so a machine gives way to the ready beat's recorded kit where it has one (never the
    /// built-in kit in place of a kit); Whole song stages the machine a groove names.
    /// 84: none the words leave out.
    func kit(for spec: GrooveSpec, groove: GrooveLibrary.KitChoice, preset: BeatPreset) -> GrooveLibrary.KitChoice {
        if case .kit(let id)? = named { return .recorded(id) }
        let choice = style(for: spec, groove: groove, preset: preset)
        guard case .recorded(let id) = choice, let own = RecordedKits.spared(id, reading.refusals), own != id else { return choice }
        let others = GrooveLibrary.kitChoices(spec.kitFamily, feel: spec.feel, machines: false).filter { other in
            if case .recorded(let id) = other { RecordedKits.spared(id, reading.refusals) == id } else { false }
        }
        return others.isEmpty ? .recorded(own) : others[variation % others.count]
    }

    private func style(for spec: GrooveSpec, groove: GrooveLibrary.KitChoice, preset: BeatPreset) -> GrooveLibrary.KitChoice {
        if let bandKit {
            var choices = [GrooveLibrary.KitChoice.recorded(bandKit)]
            for choice in GrooveLibrary.kitChoices(spec.kitFamily, feel: spec.feel, machines: false) where !choices.contains(choice) {
                if case .recorded = choice { choices.append(choice) }
            }
            return choices[variation % choices.count]
        }
        if case .machine = groove, let own = preset.recordedKit { return .recorded(own) }
        return groove
    }

    /// The song's drums in the instruments the backing puts on: the groove's recorded kit where the
    /// style band's would go.
    public func instruments(_ wanted: inout BackingPlan.Instruments) {
        guard bandKit != nil, case .recorded(let id)? = chosen else { return }
        wanted.drums = id
    }

    /// Transitions at the parts' boundaries of a new form, in the groove's feel.
    public func finish(_ project: inout Project) {
        guard newForm, let feel = firstFeel else { return }
        GrooveLibrary.ensureTransitions(in: &project, feel: feel, seed: seed)
    }
}

// MARK: - The grooves
//
// Pads: 0 kick, 1 snare, 2 closed hat (alone on 2 and 4: the hat foot), 3 open hat, 4 clap, 5 rim,
// 6 low tom, 7 mid tom, 8 high tom, 9 crash, 10 ride, 11 tambourine, 12 cowbell, 13 clave,
// 14 shaker, 15 perc (the ride bell on the studio and rock kits, the swirl on the brushes).
// Steps: X accent, x hit, o ghost, 2–4 a roll, . rest; | marks the bar; 12 steps a bar are triplets.
extension GrooveLibrary {
    static let soft: Set<GrooveSpec.Kit> = [.jazzKit, .brushes]
    static let band: Set<GrooveSpec.Kit> = [.acoustic, .breakbeat]

    static let library: [Figure] = [
        // Broken beat: modern London jazz, UK broken beat, 2-step, jungle.
        Figure(id: "london-ride", feel: .brokenBeat, lanes: [
            (10, "x.xxx.xxx.xxx.xx|x.xxx.xxx.xxx.x."), (0, "X.....x...x..x..|X..x......x....."),
            (5, "....x......x....|.......x....x..."), (1, "..o.....o.....o.|.o.......o......")],
            kits: soft.union([.acoustic, .breakbeat]), lift: [(1, "....x......x....|.......x....x..."), (3, "..............x.")],
            bridge: [(0, "X.......x.......|X.....x........."), (6, "x..x..x.x..x..x."), (8, "......x.......x.|..x.......x....."), (10, "x...x...x...x...")]),
        Figure(id: "penguin-hats", feel: .brokenBeat, lanes: [
            (2, "XoxoxoXoxoxoXoxo"), (0, "X..x..x...x.....|X..x..x.....x..."), (1, "....X.........X.|....X......X...."), (5, ".......o........")],
            kits: soft.union([.acoustic, .breakbeat]), lift: [(3, "......x.......x."), (10, "x...x...x...x...")],
            bridge: [(6, "x.x..x.xx.x..x.."), (7, "...x......x..x.."), (0, "X.......X......."), (2, "....x.......x...")]),
        Figure(id: "portico-toms", feel: .brokenBeat, lanes: [
            (6, "x..x..x...x..x..|x..x..x...x..x.."), (8, "..x.....x.....x.|.....x.....x...."), (0, "X.........x.....|X.....x........."),
            (10, "x...x...x...x...|x...x...x...x.x."), (5, "........x.......|....x.......x..."), (1, ".....o.....o..o.|..o.......o.....")],
            kits: soft.union([.acoustic, .percussion]), lift: [(1, "....o.....x....o"), (3, "..x.......x.....")],
            bridge: [(0, "X.......X......."), (10, "x.x.x.x.x.x.x.x."), (5, "........x......."), (7, "......x.......x."), (6, "x.........x.....")]),
        Figure(id: "minimal-rim", feel: .brokenBeat, lanes: [
            (10, "x..x..x.x..x..x."), (0, "X.........X.....|X.....x........."), (5, "....x.........x.|.......x....x..."), (2, "....o.......o..."),
            (1, ".......o.....o..|.o.........o....")],
            kits: soft.union([.acoustic, .percussion]), lift: [(3, "......x.......x."), (1, "............x...")],
            bridge: [(6, "x.....x.....x...|x.....x...x....."), (0, "X..............."), (10, "x.......x.......")]),
        Figure(id: "brush-broken", feel: .brokenBeat, lanes: [
            (15, "x.......x......."), (1, "..o.x..o..o.x.o.|..o.x..o.o...xo."), (0, "X.....x.......x.|X.........x....."), (2, "....x.......x...")],
            kits: soft, lift: [(10, "x.x.x.x.x.x.x.x.")]),
        Figure(id: "broken-2step", feel: .brokenBeat, lanes: [
            (0, "X.........X.....|X......x..X....."), (4, "....x.......x..."), (2, "..x...x...x...x."), (3, "..............x.|......x.........")],
            sixteenthSwing: 0.58, kits: [.tr909, .tr808, .breakbeat, .acoustic], lift: [(14, "xoxoxoxoxoxoxoxo")]),
        Figure(id: "jungle-twostep", feel: .brokenBeat, lanes: [
            (0, "X.........X.....|X.x.......X....."), (1, "....X..o.o..X..o|....X..o....X.o."), (2, "x.x.x.x.x.x.x.x."), (10, "..............x.")],
            kits: [.breakbeat, .acoustic, .tr909], lift: [(3, "..x.......x.....")]),
        Figure(id: "amen-ish", feel: .brokenBeat, lanes: [
            (0, "X.X.......XX....|..X.......X....."), (1, "....X..o.o..X..o|.o..X..o.o....X."), (10, "x.x.x.x.x.x.x.x.")],
            kits: [.breakbeat, .acoustic], lift: [(9, "................|..............x.")]),

        // Swing: the ride's spang-a-lang, the hat foot on 2 and 4, a feathered kick, comping.
        Figure(id: "spang-a-lang", feel: .swing, lanes: [
            (10, "x...x.x.x...x.x."), (2, "....x.......x..."), (0, "o.......o......."), (1, "......o.....o..o|..o.......o.....")],
            swing: 0.66, kits: soft, lift: [(1, "..........o.x...|......x.......o.")]),
        Figure(id: "brush-swing", feel: .swing, lanes: [
            (15, "x.......x......."), (1, "o.o.x.o.o.o.x.o."), (0, "o.......o......."), (2, "....x.......x...")],
            swing: 0.64, kits: soft, lift: [(10, "x...x.x.x...x.x.")]),
        Figure(id: "bebop-comp", feel: .swing, lanes: [
            (10, "x...x.x.x...x.x."), (1, "...o..o.....o...|.o.....o..o...o."), (0, "..........o.....|......x........."), (2, "....x.......x...")],
            swing: 0.66, kits: soft, lift: [(0, "..............o.")]),
        Figure(id: "uptempo-ride", feel: .swing, lanes: [
            (10, "x.x.X.x.x.x.X.x."), (2, "....x.......x..."), (1, "......o.......o.|..o.......o....."), (0, "o.......o.......")],
            swing: 0.62, kits: soft.union([.acoustic])),

        // Shuffle: triplet hats, a backbeat or a half-time shuffle.
        Figure(id: "blues-shuffle", feel: .shuffle, lanes: [
            (2, "x.xx.xx.xx.x"), (0, "x.....x.....|x.....x...x."), (1, "...x.....x..")],
            kits: band.union([.jazzKit]), lift: [(10, "x.xx.xx.xx.x")]),
        Figure(id: "train-shuffle", feel: .shuffle, lanes: [
            (1, "o.xo.xo.xo.x"), (0, "x.....x....."), (2, "...x.....x..")],
            kits: band.union(soft)),
        Figure(id: "halftime-shuffle", feel: .shuffle, lanes: [
            (2, "x.xx.xx.xx.x"), (0, "x....x......|x.......x..."), (1, "..o..oX.o..o")],
            kits: band, lift: [(3, "........x...")]),
        Figure(id: "twelve-eight", feel: .shuffle, lanes: [
            (10, "XxxXxxXxxXxx"), (0, "x.....x....."), (5, "...x.....x..")],
            kits: soft.union([.acoustic, .percussion])),

        // Half-time: trap hats, a half-time ride, drill.
        Figure(id: "halftime-hats", feel: .halfTime, lanes: [
            (0, "X.....x...x.....|X.......X..x...."), (1, "........X......."), (4, "........x......."), (2, "x.x.x.x.x.x.x3x.|x.x.x.x.x.x.33x.")],
            kits: [.tr808, .breakbeat], lift: [(3, "......x.........")]),
        Figure(id: "halftime-ride", feel: .halfTime, lanes: [
            (10, "x.x.x.x.x.x.x.x."), (0, "X......x..x.....|X.....x...x....."), (1, "..o.....X.....o.")],
            kits: band.union(soft), lift: [(9, "x...............")]),
        Figure(id: "trap-roll", feel: .halfTime, lanes: [
            (2, "x.x.x.x.x4x.x.x.|x.x.x3x.x.x.x.x."), (0, "X......x.x......|X.......X...x..."), (1, "........X......."), (3, "..............x.")],
            kits: [.tr808]),
        Figure(id: "drill-slide", feel: .halfTime, lanes: [
            (0, "X.........X.....|..X.......X....."), (1, "........X.......|........X.....x."), (2, "x..x..x.x.x..x..|x..x..x.x..x.x.x"),
            (5, "...........x....|................")],
            kits: [.tr808, .breakbeat]),

        // Afro: a 3-3-2 rim over a bounce, Tony Allen's hats, a highlife bell, amapiano shakers.
        Figure(id: "afro-bounce", feel: .afro, lanes: [
            (0, "X......x..x.....|X......x..x...x."), (5, "...x..x....x..x.|...x..x....x...."), (14, "xoxxxoxxxoxxxoxx"), (4, "........x.......")],
            kits: [.percussion, .acoustic, .tr808]),
        Figure(id: "afrobeat-hats", feel: .afro, lanes: [
            (2, "x.xxx.xxx.xxx.xx|x.x.x.xxx.xxx.x."), (0, "X.....x...x..x..|X..x....X.....x."), (1, "....x..o....x...|o...x.....o.x..o"), (3, "..x.......x.....")],
            kits: [.acoustic, .breakbeat, .percussion]),
        Figure(id: "highlife-bell", feel: .afro, lanes: [
            (12, "x.x.xx.x.x.x"), (0, "x.....x....."), (11, "..x..x..x..x"), (6, "......x..x..")],
            kits: [.percussion, .acoustic]),
        Figure(id: "amapiano-shaker", feel: .afro, lanes: [
            (0, "X...X...X...X..."), (14, "xoxoxoxoxoxoxoxo"), (5, "...x..x.......x.|...x..x...x....."), (4, "........x.......")],
            kits: [.percussion, .tr909, .tr808]),

        // Latin: bossa, a samba on brushes, dembow, a cascara.
        Figure(id: "bossa", feel: .latin, lanes: [
            (0, "X..xX..xX..xX..x"), (5, "x..x..x...x..x..|..x..x...x..x..."), (14, "XoxoXoxoXoxoXoxo")],
            kits: [.percussion, .jazzKit, .brushes, .acoustic], lift: [(10, "x.x.x.x.x.x.x.x.")]),
        Figure(id: "samba-brush", feel: .latin, lanes: [
            (0, "o...X...o...X..."), (1, "x.xxx.xxx.xx.x.x"), (14, "XxxxXxxxXxxxXxxx")],
            kits: [.percussion, .brushes, .jazzKit, .acoustic]),
        Figure(id: "dembow", feel: .latin, lanes: [
            (0, "X...X...X...X..."), (5, "...x..x....x..x."), (2, "x.x.x.x.x.x.x.x.")],
            kits: [.tr808, .percussion, .acoustic], lift: [(4, "...x..x....x..x.")]),
        Figure(id: "cascara", feel: .latin, lanes: [
            (12, "x.x.xx.x.x.xx.x."), (13, "..x.x...x..x..x.|x..x..x...x....."), (0, "...x.......x..x."), (6, "......xx......xx")],
            kits: [.percussion, .acoustic]),

        // Straight eighths: rock, a pop pocket, a floor-tom groove, the ride, a brush train, the cajón.
        Figure(id: "rock-8", feel: .straight8, lanes: [
            (2, "x.x.x.x.x.x.x.x."), (0, "X.....x.X.......|X.....x.X.x....."), (1, "....X.......X...")],
            kits: band.union([.tr909]), lift: [(10, "x.x.x.x.x.x.x.x.")]),
        Figure(id: "pop-pocket", feel: .straight8, lanes: [
            (2, "x.x.x.x.x.x.x.x."), (0, "X......xX.......|X.......X.x....."), (1, "....X.......X..o")],
            kits: band.union([.tr909])),
        Figure(id: "indie-floor", feel: .straight8, lanes: [
            (6, "x.x.x.x.x.x.x.x."), (0, "X.......X.......|X.....x.X......."), (1, "....X.......X...")],
            kits: band.union([.percussion])),
        Figure(id: "ride-8", feel: .straight8, lanes: [
            (10, "x.x.x.x.x.x.x.x."), (0, "X.......X.x.....|X......xX......."), (1, "....X.......X...")],
            kits: band.union(soft)),
        Figure(id: "train-brush", feel: .straight8, lanes: [
            (1, "xoxoXoxoxoxoXoxo"), (0, "X.......X.......")],
            kits: soft.union([.percussion])),
        Figure(id: "folk-cajon", feel: .straight8, lanes: [
            (0, "X..x..x.X..x...."), (1, "....X.......X..."), (2, "x.x.x.x.x.x.x.x.")],
            kits: [.percussion]),

        // Straight sixteenths: funk, neo soul, hand drums, the cajón, electro.
        Figure(id: "funk-16", feel: .straight16, lanes: [
            (2, "xoxoxoxoxoxoxoxo"), (0, "X.x.....x.x..x..|X.x.......x....."), (1, "....X..o.o..X..o|.o..X..o....X.o.")],
            kits: band, lift: [(3, "......x.........")]),
        Figure(id: "neo-16", feel: .straight16, lanes: [
            (2, "x.xxx.xxx.xxx.xx"), (0, "X......x..X.....|X.....x...x..x.."), (1, "....x.......x..."), (5, "..o...o....o..o.")],
            sixteenthSwing: 0.56, kits: band.union(soft)),
        Figure(id: "handdrum-16", feel: .straight16, lanes: [
            (14, "xoxoxoxoxoxoxoxo"), (0, "X.....x...X.....|X.....x..x......"), (1, "....x.......x..."), (4, "..o...o.o.o...o.")],
            kits: [.percussion]),
        Figure(id: "cajon-groove", feel: .straight16, lanes: [
            (0, "X..x....X.x.....|X..x......x..x.."), (1, "....x.......x..."), (4, ".o..o.oo.o..o.oo"), (11, "..x...x...x...x.")],
            kits: [.percussion]),
        Figure(id: "frame-dumtak", feel: .straight16, lanes: [
            (0, "X.....x...X.....|X.....x.x......."), (5, "...x.....x...x.."), (1, "....x.......x..."), (2, "x.x.x.x.x.x.x.x.")],
            kits: [.percussion]),
        Figure(id: "conga-tumbao", feel: .straight16, lanes: [
            (6, "x.....x...x..x..|x.....x...x....."), (7, "...x.......x....|...x.......x..x."), (8, "..x.....x.....x."), (0, "X.......X......."), (14, "xoxoxoxoxoxoxoxo")],
            kits: [.percussion, .acoustic]),
        Figure(id: "electro-16", feel: .straight16, lanes: [
            (2, "XxxxXxxxXxxxXxxx"), (0, "X.....x...X.....|X.....x.x.x....."), (4, "....x.......x..."), (12, "..x.......x.....")],
            kits: [.tr808, .tr909]),

        // Brush ballad: a swirl, a cross-stick ride, brush taps, a 12/8.
        Figure(id: "ballad-sweep", feel: .brushesBallad, lanes: [
            (15, "x.......x......."), (1, "....x.......x..."), (0, "x.......x.......|x..........x...."), (2, "....o.......o...")],
            kits: soft.union([.percussion])),
        Figure(id: "ballad-ride", feel: .brushesBallad, lanes: [
            (10, "x.x.x.x.x.x.x.x."), (0, "X.......x.......|X.....x........."), (5, "....x.......x...")],
            kits: soft.union([.acoustic, .percussion])),
        Figure(id: "ballad-taps", feel: .brushesBallad, lanes: [
            (1, "o.o.x.o.o.o.x.o."), (0, "x.......x......."), (2, "....x.......x...")],
            kits: soft.union([.percussion])),
        Figure(id: "twelve-eight-brush", feel: .brushesBallad, lanes: [
            (10, "XxxXxxXxxXxx"), (0, "x.....x....."), (1, "...x.....x..")],
            kits: soft.union([.acoustic, .percussion])),

        // Minimal: a ride pulse, a heartbeat under a shaker, rim ticks, a tom pulse, a swirl.
        Figure(id: "pulse-ride", feel: .sparse, lanes: [(10, "x...x...x...x..."), (0, "X..............."), (5, "........x.......")],
            kits: soft.union([.acoustic, .percussion])),
        Figure(id: "shaker-heart", feel: .sparse, lanes: [(14, "x.x.x.x.x.x.x.x."), (0, "X..x............|X..x......x.....")],
            kits: [.percussion, .acoustic]),
        Figure(id: "rim-tick", feel: .sparse, lanes: [(5, "....x.........x.|........x......."), (0, "X.........x.....|X..............."), (2, "..o...o...o...o.")],
            kits: soft.union([.acoustic, .percussion])),
        Figure(id: "tom-pulse", feel: .sparse, lanes: [(6, "x.....x.....x...|x.....x...x....."), (0, "X..............."), (10, "..x.......x.....")],
            kits: soft.union([.acoustic, .percussion])),
        Figure(id: "swirl-pad", feel: .sparse, lanes: [(15, "x...............|x.......x......."), (0, "x.......x......."), (2, "....o.......o...")],
            kits: soft),

        // Four on the floor: house, a deep shuffle, techno ride, disco.
        Figure(id: "house-classic", feel: .fourOnTheFloor, lanes: [(0, "X...X...X...X..."), (4, "....x.......x..."), (2, "..x...x...x...x.")],
            lift: [(3, "..x...x...x...x.")]),
        Figure(id: "deep-shuffle", feel: .fourOnTheFloor, lanes: [(0, "X...X...X...X..."), (4, "....x.......x..."), (2, "..x...x...x...x."), (14, "xoxoxoxoxoxoxoxo")],
            sixteenthSwing: 0.58),
        Figure(id: "techno-ride", feel: .fourOnTheFloor, lanes: [(0, "X...X...X...X..."), (10, "..x...x...x...x."), (5, "......x.......x."), (2, "x.xx.xx.x.xx.xx.")]),
        Figure(id: "disco", feel: .fourOnTheFloor, lanes: [(0, "X...X...X...X..."), (1, "....X.......X..."), (3, "..x...x...x...x."), (2, "x...x...x...x...")],
            kits: [.acoustic, .tr909, .tr808, .breakbeat]),

        // Boom bap: a classic break, a dusty one, lazy lo-fi, a ride, a G-funk roll.
        Figure(id: "boombap-classic", feel: .boomBap, lanes: [(0, "X.........X.....|X......x..X.x..."), (1, "....X.......X..."), (2, "x.x.x.x.x.x.x.x.")],
            sixteenthSwing: 0.58, kits: [.breakbeat, .acoustic, .tr808]),
        Figure(id: "dusty-break", feel: .boomBap, lanes: [
            (0, "X.x.......X.....|X.x....x.x......"), (1, "....X..o.o..X...|....X..o....X..o"), (2, "x.x.x.x.x.x.x.x."), (3, "..............x.")],
            sixteenthSwing: 0.56, kits: [.breakbeat, .acoustic]),
        Figure(id: "lofi-lazy", feel: .boomBap, lanes: [(0, "X......x..x.....|X.........x....."), (1, "....X.......X..."), (2, "x.xxx.x.x.xxx.x.")],
            sixteenthSwing: 0.62, kits: [.breakbeat, .acoustic]),
        Figure(id: "boombap-ride", feel: .boomBap, lanes: [(10, "x.x.x.x.x.x.x.x."), (0, "X.......X.x.....|X.x.......X....."), (1, "....X.......X...")],
            sixteenthSwing: 0.56, kits: [.breakbeat, .acoustic]),
        Figure(id: "gfunk-roll", feel: .boomBap, lanes: [(0, "X.....x.X.....x.|X.....x...x....."), (4, "....x.......x..."), (1, "....x.......x..."), (2, "XxxxXxxxXxxxXxx3")],
            kits: [.tr808]),
    ]
}
