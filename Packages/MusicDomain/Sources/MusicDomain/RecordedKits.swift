import Foundation

/// 64 · The kit a generated drum part plays, chosen in one place for every generator (the beat
/// machine, a track in a minute, the track builder, the assistant's sketch, the backing composer,
/// Whole song, new-song defaults and the hold previews).
///
/// Band, acoustic, lo-fi and hand-drum styles get a recorded kit from the catalog; the electronic
/// styles and the beats written for a classic machine (808, 909, 707, 606) keep their synthesized
/// machine. A kit the musician chose, own pads and pad edits are never replaced (`takesKit`), and
/// what a request names wins: a kit ("cajon", "brushes", "live drums"), a drum machine ("808"),
/// hand percussion ("congas"), else its genre ("handpan": acoustic, the cajón).
///
/// A generated pattern is then fitted to the pads the recorded kit really has (`fit`): a clap goes
/// to the snare of a drum kit, an open hat to the cajón's tambourine, a high tom to its edge, so no
/// hit falls to a synthesized pad or the built-in kit.
public enum RecordedKits {
    /// What a request says about the drums.
    public enum Wish: Equatable, Sendable {
        /// A recorded kit from the catalog (its id).
        case kit(String)
        /// A drum machine: the synthesized kit it names ("808"), nil for the style's own.
        case machine(FactoryDrumKit?)
    }

    /// Whether generators bring recorded kits and fit their patterns to them: on in the app and in
    /// tests, off under UI tests unless `--sound-defaults=59` (`Build59Launch.genreInstruments`), so
    /// older UI tests see the songs they always saw.
    public static var enabled: Bool { Build59Launch.current.genreInstruments }

    /// The kit a song with drums but no genre gets (the starter template): the studio acoustic kit.
    public static let standard = "kit-studio"

    /// The classic drum machines: a beat written for one keeps it.
    public static let machines: Set<FactoryDrumKit> = [.classic808, .punch909, .digital707, .mini606]

    // MARK: Choosing

    /// `id` when the catalog has it and it is a kit, else nil.
    static func valid(_ id: String?) -> String? {
        InstrumentCatalog.entry(id).flatMap { $0.isKit ? $0.id : nil }
    }

    /// A genre's recorded kit, from the designer's genre table (`InstrumentCatalog.defaults(for:)`):
    /// rock and synthwave the big rock kit; pop, funk and R&B the studio kit; jazz brushes; lo-fi and
    /// boom bap the lo-fi kit; acoustic and handpan the cajón; world, afro and reggaeton hand
    /// percussion. Nil for the electronic styles (their machine) and when the catalog lacks the kit.
    public static func kit(for genre: BeatPreset.Genre) -> String? {
        InstrumentCatalog.defaults(for: genre).kit
    }

    /// A ready beat's recorded kit: a beat for a classic machine keeps it (nil), a brush beat gets
    /// the brushes, every other beat its genre's kit.
    public static func kit(for preset: BeatPreset) -> String? {
        if machines.contains(preset.kit) { return nil }
        // 82: a tabla cycle is written on the tabla's own strokes; on congas and a shaker they land on the wrong pads.
        if preset.isTabla, let tabla = valid("kit-tabla") { return tabla }
        // 84: so is a darbuka's cycle on the darbuka's.
        if HandDrums.isOwn(preset.id), let drums = valid(HandDrums.kitID) { return drums }
        if preset.kit == .brushes, let brushes = valid("kit-brushes") { return brushes }
        return kit(for: preset.genre)
    }

    /// The genre a local sketch style plays (house, boom bap or West Coast hip-hop, jazz).
    public static func genre(for style: SketchStyle, feel: HipHopFeel = .boomBap) -> BeatPreset.Genre {
        switch style {
        case .house: .house
        case .hipHop: feel == .westCoast ? .westCoast : .boomBap
        case .jazz: .jazz
        }
    }

    /// A sketch style's recorded kit: the lo-fi kit for boom bap, brushes for jazz, nil (a machine)
    /// for house and West Coast.
    public static func kit(for style: SketchStyle, feel: HipHopFeel = .boomBap) -> String? {
        kit(for: genre(for: style, feel: feel))
    }

    /// The synthesized machine of a genre: the kit of its first ready beat.
    public static func machine(for genre: BeatPreset.Genre) -> FactoryDrumKit? {
        BeatPreset.presets(genre).first?.kit
    }

    /// The drums the words name themselves: a kit ("cajon", "brushes", "live drums", «живые
    /// барабаны»), a drum machine ("808", "909", "drum machine", «драм-машина», "electronic drums")
    /// or hand percussion ("percussion", "congas", «перкуссия»). An "808 bass" is a bass.
    public static func soundWish(in text: String) -> Wish? {
        if let id = valid(InstrumentRequest.plan(text)?.drums) { return .kit(id) }
        let words = RulesBackingComposer.positiveGenreWords(text)
        // 84: a guitarist who drums on the body («перкуссионная игра с ударами по корпусу», "percussive fingerstyle") is no hand percussion.
        if namesBodyHits(words), let kit = valid("kit-guitar-body") { return .kit(kit) }
        for (index, word) in words.enumerated() {
            let next = index + 1 < words.count ? words[index + 1] : ""
            // 84: "real drums instead of a drum machine" asks for no machine.
            func isReplaced() -> Bool {
                words[..<index].reversed().prefix { !InstrumentRequest.isPunctuation($0) }.prefix(4).contains { ["instead", "rather", "вместо"].contains($0) }
            }
            if let machine = machineNames[word], !isReplaced() {
                if next.hasPrefix("bass") || next.hasPrefix("бас") { continue }
                return .machine(machine)
            }
            if machineWords.contains(word) || machinePhrases.contains(where: { word.hasPrefix($0.0) && next.hasPrefix($0.1) }), !isReplaced() {
                return .machine(nil)
            }
            if percussionStems.contains(where: { word.hasPrefix($0) }) || handDrumPhrases.contains(where: { word.hasPrefix($0.0) && next.hasPrefix($0.1) }),
               let kit = valid("kit-hand-percussion") {
                return .kit(kit)
            }
        }
        return nil
    }

    /// The kit (or machine) of the genre the words point to (`genre(in:)`).
    public static func genreWish(in text: String) -> Wish? {
        guard let genre = RecordedKits.genre(in: text) else { return nil }
        return wish(for: genre)
    }

    /// The genre the words name first: a style word in reading order ("Trap, indie pop vibes": trap;
    /// "handpan lo-fi": lo-fi), else an instrument or drum that points to one
    /// (`RulesBackingComposer.genre(for:)`: "handpan with a soft beat" is acoustic).
    /// 84: a kind of a broad word, or an artist, comes first ("electronic, lo-fi": lo-fi).
    public static func genre(in text: String) -> BeatPreset.Genre? {
        let words = RulesBackingComposer.positiveGenreWords(text)
        if let genre = RulesBackingComposer.firstGenre(words) { return StyleBand.exactGenre(words) ?? genre }
        return RulesBackingComposer.genre(for: text)
    }

    /// A genre's kit, else its machine.
    public static func wish(for genre: BeatPreset.Genre) -> Wish {
        kit(for: genre).map(Wish.kit) ?? .machine(machine(for: genre))
    }

    /// The kit a plan's drum instrument names (Claude's `instruments.drums`), nil for none.
    public static func planWish(_ asked: String?) -> Wish? {
        let text = (asked ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.lowercased() != "none", let found = InstrumentCatalog.repair(text, role: .drums), found.entry.isKit else { return nil }
        return .kit(found.entry.id)
    }

    /// The backing composer's kit: the one the plan names, else a kit the request's words name
    /// ("cajon", "congas"), else their genre's recorded kit. A drum machine or a genre without a kit
    /// says nothing: a placed beat cannot bring a machine's samples, so each beat keeps its own (a
    /// band beat its recorded kit), never the built-in kit in place of a kit it has.
    public static func backingWish(plan asked: String?, words: String) -> Wish? {
        if let wish = planWish(asked) { return wish }
        switch soundWish(in: words) {
        case .kit(let id)?: return .kit(id)
        case .machine?: return nil
        case nil: break
        }
        if case .kit(let id)? = genreWish(in: words) { return spared(id, InstrumentRequest.Refusals(words)).map(Wish.kit) }
        return nil
    }

    /// 84 · The kit in place of one the words leave out ("folk, no cajon", «латина без конг», "a jazz trio, no brushes"): other hands for hands,
    /// a drum set for the brushes. The style's own kit came in all the same. Nil when nothing is left.
    static func spared(_ id: String, _ refused: InstrumentRequest.Refusals) -> String? {
        func plays(_ id: String) -> Bool { valid(id) != nil && InstrumentCatalog.entry(id).map(refused.covers) == false }
        guard !plays(id) else { return id }
        return (isPlayedWithSticks(.kit(id)) ? ["kit-studio", "kit-brushes", "kit-rock"] : ["kit-hand-percussion", "kit-cajon", "kit-brushes", "kit-studio"]).first(where: plays)
    }

    /// 84 · The beats named after drums of their own, and what plays where the words leave those out ("no cajon": no "Cajon Pop" either).
    private static let namedBeats: [(beat: String, kit: String, other: String)] = [
        ("acoustic-cajon-pop", "kit-cajon", "acoustic-handpan-pulse"), ("acoustic-frame-dumtak", HandDrums.kitID, "acoustic-handpan-pulse"),
        ("acoustic-shaker-only", "kit-hand-percussion", "acoustic-handpan-pulse"), ("acoustic-ballad-brushes", "kit-brushes", "acoustic-downtempo"), ("jazz-brushes", "kit-brushes", "live-jazz-1"),
    ]
    static func spared(rhythm id: String, _ refused: InstrumentRequest.Refusals, words: [String]) -> String {
        if let named = namedBeats.first(where: { $0.beat == id }) { return InstrumentCatalog.entry(named.kit).map(refused.covers) == true ? named.other : id }
        // The cycles of a tabla or a darbuka they leave out: any other hands play the desert groove. "No tombak": nor does the darbuka play the tombak's.
        if HandDrums.isOwn(id) {
            let kit = id.hasPrefix("tabla-") ? HandDrums.tablaID : HandDrums.kitID
            if InstrumentCatalog.entry(kit).map(refused.covers) == true, !InstrumentRequest.readings(words).contains(where: { !$0.negated && $0.entry.id == kit }) { return "world-desert" }
            return id == "world-tombak" && HandDrums.refuses(.tombak, in: words) ? "world-maqsum" : id
        }
        // "House, no 909": no "909 House".
        guard let preset = BeatPreset.preset(id), let machine = ["808", "909", "707", "606"].first(where: { preset.title.contains($0) }),
              words.indices.contains(where: { words[$0].hasPrefix(machine) && InstrumentRequest.negated(words, at: $0) }) else { return id }
        return BeatPreset.presets(preset.genre).first { !$0.title.contains(machine) }?.id ?? id
    }

    /// 84 · The words name a drum machine ("808 drums"): it stays, whatever other sound they refuse ("808 drums, no GM drums").
    static func namesMachine(_ text: String) -> Bool { if case .machine? = soundWish(in: text) { true } else { false } }

    /// The track builder's kit: what the description names, else a genre the builder's three
    /// styles cannot play ("rock", "handpan", "reggaeton"), else the brief's style and feel.
    /// 84: "no electronic drums" plays a real kit instead of the style's machine.
    public static func wish(for brief: TrackBrief, prompt: String) -> Wish {
        if namesMachine(prompt), let named = soundWish(in: prompt) { return named }
        var found = HandDrums.ofDraft(prompt).flatMap { valid($0.kit) }.map(Wish.kit) ?? styleWish(for: brief, prompt: prompt)
        if case .kit(let id) = found, let own = spared(id, InstrumentRequest.Refusals(prompt)) { found = .kit(own) }   // 84
        if DrumWish.of(prompt).handsOnly, isPlayedWithSticks(found) { return .kit("kit-hand-percussion") }
        return InstrumentRequest.refusesSyntheticDrums(prompt) && isMachine(found) ? .kit("kit-studio") : found
    }

    /// 84 · A drum machine's sound: a synthesized kit, also the one a beat brings by itself (nil), or the sampled lo-fi one.
    static func isMachine(_ wish: Wish?) -> Bool { if case .kit(let id)? = wish { id == "kit-lofi" } else { true } }

    /// 84 · A drum set or a machine, not drums played by hand.
    static func isPlayedWithSticks(_ wish: Wish?) -> Bool {
        guard case .kit(let id)? = wish else { return true }
        return !["kit-hand-percussion", "kit-cajon", "kit-frame-drums", "kit-african", "kit-tabla", "kit-guitar-body"].contains(id)
    }

    /// 84 · The kit of hands the words name ("cajon, no drum kit", "body hits, no drums"), else the hand percussion.
    static func handKit(in words: String) -> String {
        let named = soundWish(in: words)
        if case .kit(let id)? = named, !isPlayedWithSticks(named) { return id }
        return "kit-hand-percussion"
    }

    private static func styleWish(for brief: TrackBrief, prompt: String) -> Wish {
        if let wish = soundWish(in: prompt) { return wish }
        // 65: the kit of the groove the library wrote (`GrooveArrangement`), varied between takes;
        // 66: the style profile shapes that groove (`GrooveSpec.trackBuilder`).
        if GrooveLibrary.enabled, brief.drums != false, (brief.songForm?.arrangement ?? .groove) == .groove {
            return GrooveLibrary.wish(for: GrooveSpec.trackBuilder(brief, prompt: prompt))
        }
        // 66: the style profile's kit where no groove of the library plays (London jazz: an acoustic
        // kit, brushes when minimal; electronic: a machine).
        if let profile = brief.styleProfile {
            if let id = profile.kitID { return .kit(id) }
            if profile.kit == .electronic { return .machine(nil) }
        }
        if let genre = RecordedKits.genre(in: prompt), !sketchGenres.contains(genre) { return wish(for: genre) }
        let styled = genre(for: brief.style, feel: brief.hipHopFeel)
        return kit(for: styled).map(Wish.kit) ?? .machine(sketchMachine(brief.style, feel: brief.hipHopFeel))
    }

    /// The genres the local styles already stand for.
    static let sketchGenres: Set<BeatPreset.Genre> = [.house, .boomBap, .lofi, .jazz, .westCoast]

    /// The synthesized kit a sketch style plays when it has no recorded one.
    static func sketchMachine(_ style: SketchStyle, feel: HipHopFeel) -> FactoryDrumKit {
        switch style {
        case .house: .house
        case .hipHop: feel == .westCoast ? .coast : .boomBap
        case .jazz: .brushes
        }
    }

    /// 84 · Hits on a guitar's body: "hits on the body", «удары по корпусу», «перкуссия по деке», "body hits", "percussive fingerstyle",
    /// «перкуссионная игра на гитаре». The words must name a guitar or a way of playing one (a cajon has a body too).
    static func namesBodyHits(_ words: [String]) -> Bool { bodyHits(words) != nil }

    /// The words that name them, from the first to the last.
    static func bodyHits(_ words: [String]) -> Range<Int>? {
        let guitars = ["guitar", "гитар", "fingerstyle", "fingerpick", "fingering", "фингерстайл", "фингерпик", "перебор"]
        let hits = ["удар", "стук", "постук", "простук", "шлепк", "хлопк", "hit", "slap", "tap", "knock", "thump", "drumming"]
        let bodies: Set<String> = ["body", "soundboard", "корпус", "корпуса", "корпусу", "корпусе", "корпусом", "дека", "деки", "деке", "деку", "декой", "декам"]
        func hit(_ word: String) -> Bool { hits.contains { word.hasPrefix($0) } && !word.hasPrefix("ударн") }
        func percussive(_ word: String) -> Bool { word.hasPrefix("percuss") || word.hasPrefix("перкусс") }
        func guitar(_ word: String) -> Bool { guitars.contains { word.hasPrefix($0) } }
        guard words.contains(where: guitar) else { return nil }
        for index in words.indices {
            let word = words[index], after = words[(index + 1)...].prefix(4)
            if hit(word) || percussive(word), let body = after.firstIndex(where: bodies.contains) { return index..<(body + 1) }
            if bodies.contains(word), let next = after.first, hit(next) || percussive(next) { return index..<(index + 2) }
            if word.hasPrefix("percussive") || word.hasPrefix("перкуссионн"), after.prefix(3).contains(where: guitar) { return index..<(index + 1) }
        }
        return nil
    }

    static let machineNames: [String: FactoryDrumKit] = ["808": .classic808, "tr808": .classic808, "909": .punch909, "tr909": .punch909,
                                                         "707": .digital707, "606": .mini606]
    static let machineWords: Set<String> = ["edm", "electronic", "электронный", "электронная", "электронное", "электронные", "электроника"]
    static let machinePhrases: [(String, String)] = [("drum", "machine"), ("драм", "машин"), ("synth", "drum"), ("электронн", "барабан"),
                                                     ("электронн", "ударн"), ("electronic", "drum")]
    static let percussionStems = ["percuss", "перкусс", "conga", "конга", "конги", "bongo", "бонго", "shaker", "шейкер"]
    static let handDrumPhrases: [(String, String)] = [("hand", "drum"), ("hand", "percuss"), ("ручн", "барабан"), ("ручн", "перкусс")]

    // MARK: Putting a kit on

    /// Whether a generator may put a kit on this drum track: it has no recorded kit, pad samples or
    /// pad edits of its own and is not locked.
    public static func takesKit(_ track: Track) -> Bool {
        track.role == .drums && track.studioSound == nil && (track.padSamples ?? [:]).isEmpty && (track.padEdits ?? [:]).isEmpty && track.locked != true
    }

    /// Whether the drum track plays any hit.
    public static func hasDrums(_ project: Project) -> Bool {
        guard let track = project.tracks.first(where: { $0.role == .drums }) else { return false }
        let used = Set(track.clips.filter { $0.muted != true }.map(\.patternID))
        return project.patterns.contains { used.contains($0.id) && !$0.drums.isEmpty }
    }

    /// Puts `kit` on a generated song's drum track when the track takes one, then fits the drum
    /// patterns (`ids`, all when nil) to the kit the track ends up with, also one the musician chose.
    /// A kit just put on plays the ready beats placed before it too; patterns the musician wrote stay
    /// as written. True when the kit was put on.
    @discardableResult
    public static func apply(_ kit: String?, to project: inout Project, fitting ids: Set<UUID>? = nil) -> Bool {
        guard let index = project.tracks.firstIndex(where: { $0.role == .drums }) else { return false }
        var placed = false
        let last = project.tracks[index]
        if let kit = valid(kit), takesKit(last), (try? project.setKit(kit)) != nil {
            placed = true
            // 84: nobody picked this kit, it came with the beat.
            AppMusic.kitCame(with: project.tracks[index], to: &project, last: last)
        }
        var fitting = ids
        if placed, let chosen = ids { fitting = chosen.union(project.patterns.compactMap { $0.template == nil ? nil : $0.id }) }
        fit(&project, patterns: fitting)
        return placed
    }

    /// The synthesized machine's 16 pads for a generated drum track that would otherwise play the
    /// built-in kit (hits, no kit, no pads): the machine its ready beats were written for (the beat
    /// used most), else `fallback`. Returns the one-shots to stage with the song, empty when nothing
    /// changed.
    public static func addMachine(to project: inout Project, fallback: FactoryDrumKit? = nil) throws -> [(pad: Int, asset: SampleAsset, data: Data)] {
        guard let index = project.tracks.firstIndex(where: { $0.role == .drums }), takesKit(project.tracks[index]), hasDrums(project) else { return [] }
        var counts: [FactoryDrumKit: Int] = [:]
        for clip in project.tracks[index].clips where clip.muted != true {
            guard let template = project.patterns.first(where: { $0.id == clip.patternID })?.template else { continue }
            // 65: a groove of the library names its machine (`GrooveLibrary.machine(template:)`).
            if let machine = GrooveLibrary.machine(template: template) { counts[machine, default: 0] += clip.length; continue }
            guard let preset = BeatPreset.preset(template) else { continue }
            counts[preset.kit, default: 0] += clip.length
        }
        let written = counts.max { $0.value == $1.value ? $0.key.rawValue > $1.key.rawValue : $0.value < $1.value }?.key
        guard let machine = written ?? fallback else { return [] }
        let pads = try PaletteEngine.kit(machine)
        project.tracks[index].padSamples = Dictionary(uniqueKeysWithValues: pads.map { ($0.pad, $0.asset) })
        return pads
    }

    // MARK: Fitting a pattern to the kit

    /// Hits closer than this on one pad after fitting are one hit (the louder).
    static let mergeTicks = 30

    /// Where a hit goes when the kit lacks its pad, nearest sound first. Pads: 0 kick, 1 snare,
    /// 2 closed hat, 3 open hat, 4 clap, 5 rim, 6–8 toms, 9 crash, 10 ride, 11 tambourine,
    /// 12 cowbell, 13 clave, 14 shaker, 15 perc.
    static let substitutes: [Int: [Int]] = [
        0: [6], 1: [5, 4, 0], 2: [14, 11, 10, 15], 3: [11, 9, 2, 14], 4: [1, 5], 5: [13, 1], 6: [7, 8, 0], 7: [6, 8, 1],
        8: [7, 6, 1], 9: [3, 10, 11], 10: [15, 2, 14], 11: [14, 2, 3], 12: [15, 13, 5], 13: [5, 12, 15], 14: [11, 2], 15: [12, 13, 5],
    ]

    /// Kits whose pads mean something else: on the cajón a clap or a backbeat percussion is the slap
    /// (its pad 4 is a ghost note), toms are its edge; on the African drums hats and shakers are
    /// the short treble, the open hat the treble, a clap the tenor and a rim the darbuka.
    static let overrides: [String: [Int: Int]] = [
        "kit-cajon": [4: 1, 7: 5, 8: 5, 15: 1],
        "kit-african": [2: 8, 3: 7, 4: 1, 5: 9, 11: 15, 12: 15, 13: 8, 14: 8],
    ]

    /// The pads a drum track's recorded kit plays: the kit's own plus the musician's own pads that
    /// have a sample. Nil without a recorded kit (every pad plays its sample or the built-in kit).
    public static func playablePads(_ track: Track) -> Set<Int>? {
        guard let entry = InstrumentCatalog.entry(track.studioSound), entry.isKit else { return nil }
        let pads = entry.kitPads ?? Set(0..<16)
        return pads.union(ownPads(track))
    }

    static func ownPads(_ track: Track) -> Set<Int> {
        Set((track.studioKitOwnPads ?? []).filter { track.padSamples?[$0] != nil })
    }

    /// The pad a hit on `pad` plays on kit `id` covering `pads`; `own` pads keep their hits.
    static func target(_ pad: Int, kit id: String, pads: Set<Int>, own: Set<Int>) -> Int {
        if own.contains(pad) { return pad }
        if let moved = overrides[id]?[pad], pads.contains(moved) { return moved }
        if pads.contains(pad) { return pad }
        return (substitutes[pad] ?? []).first(where: pads.contains) ?? pad
    }

    /// `events` moved to the pads the track's recorded kit has; unchanged without a recorded kit.
    public static func fit(_ events: [DrumEvent], to track: Track) -> [DrumEvent] {
        guard let id = InstrumentCatalog.entry(track.studioSound).flatMap({ $0.isKit ? $0.id : nil }), let pads = playablePads(track) else { return events }
        return fit(events, kit: id, pads: pads, own: ownPads(track))
    }

    /// `events` on kit `id` covering `pads`. A moved hit that lands on a hit of its new pad (within
    /// `mergeTicks`) joins it: one hit, the louder velocity. Order and ids are kept.
    static func fit(_ events: [DrumEvent], kit id: String, pads: Set<Int>, own: Set<Int>) -> [DrumEvent] {
        let targets = events.map { target($0.pad, kit: id, pads: pads, own: own) }
        guard zip(events, targets).contains(where: { $0.pad != $1 }) else { return events }
        // Hits already on a playable pad first, so a moved hit joins them, not the other way round.
        let order = events.indices.filter { targets[$0] == events[$0].pad } + events.indices.filter { targets[$0] != events[$0].pad }
        var kept: [Int: DrumEvent] = [:]
        var onPad: [Int: [Int]] = [:]
        for index in order {
            var event = events[index]
            event.pad = targets[index]
            if let twin = onPad[event.pad]?.first(where: { abs(events[$0].tick - event.tick) <= mergeTicks }) {
                let louder = max(kept[twin]?.velocity ?? 0, event.velocity)
                kept[twin]?.velocity = louder
                continue
            }
            kept[index] = event
            onPad[event.pad, default: []].append(index)
        }
        return kept.keys.sorted().compactMap { kept[$0] }
    }

    /// Where the hits a song adds as it plays sound on its drum track (a session player's fill or
    /// crash, a transition's fill and crash, a dense part's crash): pad → the nearest pad of the
    /// track's recorded kit, so a tom run on the cajón plays its edge and bass, not the built-in kit.
    /// Every pad stays itself without a recorded kit, and under UI tests.
    public static func padMap(for track: Track) -> [Int] {
        guard enabled, let id = InstrumentCatalog.entry(track.studioSound).flatMap({ $0.isKit ? $0.id : nil }), let pads = playablePads(track) else {
            return Array(0..<16)
        }
        let own = ownPads(track)
        return (0..<16).map { target($0, kit: id, pads: pads, own: own) }
    }

    /// Fits the drum track's patterns (`ids`, every one it plays when nil) to its recorded kit.
    public static func fit(_ project: inout Project, patterns ids: Set<UUID>? = nil) {
        guard let track = project.tracks.first(where: { $0.role == .drums }), playablePads(track) != nil else { return }
        let used = Set(track.clips.map(\.patternID))
        for index in project.patterns.indices where used.contains(project.patterns[index].id) && (ids?.contains(project.patterns[index].id) ?? true) {
            project.patterns[index].drums = fit(project.patterns[index].drums, to: track)
        }
    }

    // MARK: Previews

    /// The recorded kits the new-project cards play (the starter template and each genre's first
    /// beat), so they can be decoded before a card is held.
    public static var previewKits: Set<String> {
        var kits = Set(BeatPreset.Genre.allCases.compactMap { genre in BeatPreset.presets(genre).first.flatMap { preset in kit(for: preset) } })
        if let standard = valid(standard) { kits.insert(standard) }
        return kits
    }
}
