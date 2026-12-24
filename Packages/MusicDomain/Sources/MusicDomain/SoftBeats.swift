import Foundation

// MARK: - 84 · The soft beats of hands

/// 84 · "Shaker Only", "Handpan Pulse", "Frame Drum Dum-Tak" and "Cajon Pop" gave one and the same part: since 80 a drummer's phrases
/// replace every acoustic beat, and all four became his kick, backbeat and hats (132 snares where a shaker was asked for). A soft beat
/// now keeps its own strokes and sounds; the drummer gives it his timing, his dynamics, his ghost strokes and the rhythm of his fill.
enum SoftBeats {
    static let shaker = "acoustic-shaker-only", pulse = "acoustic-handpan-pulse", dumtak = "acoustic-frame-dumtak", cajon = "acoustic-cajon-pop"
    static let ids: Set<String> = [shaker, pulse, dumtak, cajon]

    /// The soft beats a song plays as they are written. A jazz song's own beats are named only for their feel where the app picks them (its own
    /// plan, an answer's beat turned to the style): its drummer plays his kit. One the answer itself names is heard: a shaker always, the others
    /// beside a handpan.
    static func written(in plan: BackingPlan, words: String, handpan: Bool, brief: BackingBrief, project: Project) -> Set<String> {
        guard isJazz(words) else { return ids }
        let beats = plan.sections.map(\.rhythm), named = ids.intersection(beats)
        guard !named.isEmpty, RulesBackingComposer.plan(brief, project: project).sections.map(\.rhythm) != beats else { return [] }
        guard handpan else { return named.intersection([shaker]) }
        // On a drum kit the answer picked itself the cajón's pop beat is the backbeat a jazz song must not have: the drummer's broken beat stays.
        if case .kit(let id)? = RecordedKits.planWish(plan.instruments?.drums), id != "kit-cajon" { return named.subtracting([cajon]) }
        return named
    }

    static func isJazz(_ words: String) -> Bool {
        let profile = MusicStyleProfile.resolve(words: words)
        return profile?.family == .jazz || [.londonJazz, .nordicJazz, .spiritualJazz].contains(profile?.subFamily) || ["jazz-trio", "gypsy-jazz", "big-band", "modern-jazz"].contains(StyleBand.band(for: words)?.id)
    }

    /// The song has a handpan, its band brings one, or its words name one.
    static func hasHandpan(_ words: String, in project: Project, band: BackingPlan.Instruments? = nil) -> Bool {
        project.tracks.contains { $0.studioSound == "hang" } || namesHandpan(words)
            || [band?.chords, band?.melody].contains { $0.flatMap { InstrumentCatalog.repair($0) }?.entry.id == "hang" }
    }

    /// A handpan in the song, or one the musician plays over it.
    static func namesHandpan(_ words: String) -> Bool {
        InstrumentRequest.readings(InstrumentRequest.words(words)).contains { $0.entry.id == "hang" && (!$0.negated || $0.own) }
    }

    /// The way into and out of a part that hands play, without a drum kit's fill and cymbals (a crash covers a soft beat, and on the hand kits
    /// its pad is another drum). A boundary left with nothing gets the bass's step into the next part.
    static func bare(_ transition: SectionTransition, crash: Bool = false, fill: Bool = false) -> SectionTransition {
        var bare = transition
        if !crash { bare.crash = nil }
        if !fill { bare.fill = nil; bare.swell = nil }
        return bare.isEmpty ? SectionTransition(beats: 1, pickup: true) : bare
    }

    /// No crash from the part before into a soft beat.
    static func enter(_ index: Int, in project: inout Project) {
        guard index > 0, let transition = project.sections[index - 1].transition, transition.crash == true else { return }
        project.sections[index - 1].transition = bare(transition, fill: true)
    }

    // MARK: Sounds

    /// What a stroke does in a beat: the low pulse, the answer to it, or the time.
    enum Lane: CaseIterable { case low, answer, time }
    static func lane(_ pad: Int) -> Lane {
        switch pad { case 0: .low; case 1, 4, 5, 6, 7, 8, 12, 13, 15: .answer; default: .time }
    }

    /// The pad of the song's kit that plays a beat's pad. A handpan's quiet percussion is never a slap or a snare: the edge of the
    /// cajón, the rim of a drum kit. The recorded shakers of the cajón and the frame drums are too soft to hear beside them, so the
    /// finger tips and a riq keep the time there.
    static func voice(_ pad: Int, kit: String?, light: Bool = false, handpan: Bool = false) -> Int {
        switch (kit, pad) {
        case ("kit-cajon", 14): 2
        case ("kit-cajon", 15): 5
        case ("kit-cajon", 5): light ? 2 : 5
        case ("kit-hand-percussion", 5): 8
        case ("kit-hand-percussion", 11): 3
        case ("kit-frame-drums", 14): 11
        case ("kit-frame-drums", 15): 8
        case ("kit-studio", 15), ("kit-rock", 15), ("kit-lofi", 15), ("kit-brushes", 15): 5
        case ("kit-studio", 1), ("kit-rock", 1), ("kit-lofi", 1), ("kit-brushes", 1): handpan ? 5 : 1
        default: pad
        }
    }

    /// The pads a soft beat may play on a kit.
    static func pads(_ preset: BeatPreset, kit: String?, handpan: Bool = false) -> Set<Int> {
        Set(preset.lanes.flatMap { lane in [false, true].map { voice(lane.pad, kit: kit, light: $0, handpan: handpan) } })
    }

    /// The hand kits. Their strong recordings start at velocity 89, some 14 dB above the soft ones: a main stroke stays above it.
    static let hands: Set<String> = ["kit-cajon", "kit-hand-percussion", HandDrums.kitID, "kit-african"]

    // MARK: Playing

    /// `preset` for a whole part with the touch of the drummer whose part is `played` (his beat, then his fill from `fillStart`).
    static func play(_ preset: BeatPreset, touch played: [DrumEvent], length: Int, fillStart: Int? = nil, energy: SectionEnergy, kit: String?, handpan: Bool, dice: FeelDice) -> [DrumEvent] {
        let own = BeatDraft(preset, recordedKits: false).drumEvents(), loop = max(1, preset.steps / 16) * barTicks, step = ppq / 4
        let end = min(length, fillStart ?? length), lanes = Set(own.map { lane($0.pad) })
        let beat = played.filter { $0.tick < end }.sorted { $0.tick < $1.tick }
        let level = energy == .calm ? -8 : energy == .dense ? 5 : 0, layered = kit.map(hands.contains) == true
        func pad(_ lane: Lane, light: Bool) -> Int? {
            let of = preset.lanes.map(\.pad).filter { Self.lane($0) == lane }
            return (light ? of.last : of.first).map { voice($0, kit: kit, light: light, handpan: handpan) }
        }
        // How hard he plays each lane on average: a stroke follows him up and down from there.
        var mean: [Lane: Double] = [:], byBar: [Int: [DrumEvent]] = [:]
        for lane in Lane.allCases {
            let all = beat.filter { Self.lane($0.pad) == lane }.map { Double($0.velocity) }
            mean[lane] = all.isEmpty ? 80 : all.reduce(0, +) / Double(all.count)
        }
        for hit in beat { byBar[(hit.tick + step / 2) / barTicks, default: []].append(hit) }
        func near(_ tick: Int, _ lane: Lane?) -> DrumEvent? {
            (byBar[(tick + step / 2) / barTicks] ?? []).filter { abs($0.tick - tick) <= 60 && (lane == nil || Self.lane($0.pad) == lane) }.min { abs($0.tick - tick) < abs($1.tick - tick) }
        }
        var hits: [DrumEvent] = []
        func add(_ tick: Int, _ pad: Int, _ velocity: Int, main: Bool = false) {
            guard tick < length else { return }
            // The finger tips of the cajón keep the time on their soft recordings; a riq needs its strong ones.
            let range = !layered ? 24...116 : pad == 2 && kit == "kit-cajon" ? 40...86 : main || (kit == HandDrums.kitID && pad == 11) ? 89...116 : 30...112
            let velocity = max(range.lowerBound, min(range.upperBound, velocity))
            // Two strokes of one hand at once are one, the louder.
            if let twin = hits.lastIndex(where: { $0.pad == pad && abs($0.tick - tick) <= 60 }) { hits[twin].velocity = max(hits[twin].velocity, velocity); return }
            hits.append(DrumEvent(tick: max(0, tick), pad: pad, velocity: velocity))
        }
        // The beat's own strokes, on his time.
        for start in stride(from: 0, to: end, by: loop) {
            for stroke in own where start + stroke.tick < end {
                let at = start + stroke.tick, lane = Self.lane(stroke.pad), light = stroke.velocity < 80 && stroke.pad != 11
                let his = near(at, lane), place = his ?? near(at, nil)
                // 85: a hand goes on with its light strokes (`DrumTouch`); a shaker alone, all sixteenths, breathes.
                if light, his == nil, stroke.pad == 14, dice.unit(tick: at, pitch: stroke.pad, salt: 2) < 0.15 { continue }
                let drift = place.map { max(-40, min(40, $0.tick - at)) } ?? Int((dice.signed(tick: at, pitch: stroke.pad, salt: 3) * 12).rounded())
                let push = his.map { max(-12, min(12, (Double($0.velocity) - (mean[lane] ?? 80)) * 0.4)) } ?? dice.signed(tick: at, pitch: stroke.pad, salt: 4) * 7
                // The time leans on the beat; between the beats it is lighter.
                let lean = lane == .time && at % ppq != 0 ? -10 : 0
                add(at + drift, voice(stroke.pad, kit: kit, light: light, handpan: handpan), (stroke.velocity > 110 ? 105 : light ? 62 : 97) + level + lean + Int(push.rounded()), main: !light && lane != .time)
            }
        }
        // What he plays between them: low strokes and ghosts on the nearest sixteenth, never his backbeat.
        let more = energy == .calm ? 0.12 : energy == .dense ? 0.5 : 0.3
        for hit in beat {
            let lane = Self.lane(hit.pad), chance = dice.unit(tick: hit.tick, pitch: hit.pad, salt: 5), grid = (hit.tick + step / 2) / step * step
            guard lanes.contains(lane), grid < end, !own.contains(where: { Self.lane($0.pad) == lane && $0.tick == grid % loop }) else { continue }
            let at = grid + max(-30, min(30, hit.tick - grid))
            switch lane {
            case .low: if hit.velocity >= 40, chance < more, let pad = pad(.low, light: false) { add(at, pad, 50 + hit.velocity / 4 + level) }
            case .answer: if hit.velocity < 60, chance < more + 0.2, let pad = pad(.answer, light: true) { add(at, pad, 34 + hit.velocity / 3) }
            case .time: if chance < more * 0.6, let pad = pad(.time, light: false) { add(at, pad, 40 + hit.velocity / 5) }
            }
        }
        // His fill, on these sounds; no crash.
        if let fillStart {
            for hit in played where hit.tick >= fillStart && hit.pad != 9 {
                let wanted: Lane = hit.pad == 0 || hit.pad == 6 ? .low : Self.lane(hit.pad), light = hit.velocity < 70
                guard let pad = pad(wanted, light: light) ?? pad(.answer, light: light) ?? pad(.time, light: !light) else { continue }
                add(hit.tick, pad, min(108, hit.velocity * 9 / 10 + 8 + level))
            }
        }
        return hits.sorted { $0.tick == $1.tick ? $0.pad < $1.pad : $0.tick < $1.tick }
    }

    /// A soft beat was played for the whole of the part, calm or full from the start: no hats or crash are added to it later. The two
    /// bars the beat machine loops are shaped like any beat.
    static func plays(_ section: Section, in project: Project) -> Bool {
        guard let track = project.tracks.first(where: { $0.role == .drums }) else { return false }
        return track.clips.contains { clip in
            guard clip.start == section.start, clip.muted != true, let pattern = project.patterns.first(where: { $0.id == clip.patternID }),
                  let id = pattern.template, ids.contains(id), let preset = BeatPreset.preset(id) else { return false }
            return pattern.length > max(1, preset.steps / 16) * barTicks
        }
    }

    /// The soft beats of parts no drummer plays (a lo-fi song's shaker): the same strokes with a touch of their own.
    static func perform(_ project: inout Project, words: String, beats: Set<String>, sections allowed: Set<UUID>, seed: UInt64) -> Set<UUID> {
        guard let track = project.tracks.firstIndex(where: { $0.role == .drums }), project.tracks[track].locked != true else { return [] }
        let kit = project.tracks[track].studioSound, handpan = hasHandpan(words, in: project)
        var made = Set<UUID>()
        for (index, section) in project.sections.enumerated() where allowed.contains(section.id) && !DrumPhrases.plays(section, in: project) {
            guard let rhythm = section.backing?.rhythm, beats.contains(rhythm), let preset = BeatPreset.preset(rhythm), !BackingEditor.hasHandMadeDrums(project, sectionID: section.id),
                  !Arrangement.materialize(project, track: project.tracks[track], section: section).drums.isEmpty else { continue }
            if let players = section.backing?.players, !(players.drums?.isNeutral ?? true) || players.frozen?.contains(.drums) == true { continue }
            var pattern = Pattern(length: section.length)
            pattern.drums = play(preset, touch: [], length: section.length, energy: section.backing?.resolvedEnergy ?? .normal, kit: kit, handpan: handpan,
                                 dice: FeelDice(base: seed ^ (UInt64(index + 1) &* 0x9e37_79b9_7f4a_7c15)))
            pattern.template = preset.id
            BeatMachine.place(pattern, on: track, section: section, in: &project)
            enter(index, in: &project)
            // Nor a drum kit's fill or a cymbal out of it.
            if let transition = project.sections[index].transition, transition.stop == nil { project.sections[index].transition = bare(transition, crash: true) }
            made.insert(pattern.id)
        }
        if !made.isEmpty { project.removeUnusedPatterns() }
        return made
    }

    // MARK: The kit

    /// The kits a soft beat is heard on, its own first: only the hand percussion and the studio kit have a shaker loud enough to play alone.
    static let kits: [String: [String]] = [
        shaker: ["kit-hand-percussion", "kit-studio"], pulse: ["kit-hand-percussion", "kit-cajon", "kit-studio", HandDrums.kitID],
        dumtak: [HandDrums.kitID, "kit-hand-percussion", "kit-cajon"], cajon: ["kit-cajon"],
    ]

    /// The kit of a song that plays soft beats when its words name no drums: the one it has where that will do. Nil without a soft beat,
    /// and for the answer's own choice (`picked`), which gives way only to a shaker nobody would hear.
    /// `refused`: never one the words leave out.
    static func kit(for rhythms: [String], written: Set<String> = ids, current: String?, picked: Bool, variation: Int, refused: InstrumentRequest.Refusals? = nil) -> String? {
        let beats = Set(rhythms.filter { $0 != "none" && !$0.isEmpty }), soft = beats.intersection(written)
        guard soft.contains(shaker) || (!soft.isEmpty && soft == beats && !picked) else { return nil }
        func allowed(_ beat: String) -> [String] { (kits[beat] ?? []).filter { kit in InstrumentCatalog.entry(kit).map { refused?.covers($0) == true } != true } }
        let first = allowed(soft.contains(shaker) ? shaker : soft.contains(cajon) ? cajon : soft.contains(dumtak) ? dumtak : pulse), own = first.isEmpty ? allowed(pulse) : first
        guard !own.isEmpty else { return nil }
        let common = own.filter { kit in soft.allSatisfy { kits[$0]?.contains(kit) == true } && RecordedKits.valid(kit) != nil }
        if let current, common.contains(current) { return current }
        // Beside a drum kit's beats the shaker of the studio kit; a dum-tak alone on the frame drums.
        if soft != beats { return RecordedKits.valid("kit-studio") }
        let pool = common.isEmpty ? own : beats == [dumtak] ? [HandDrums.kitID] : common
        return RecordedKits.valid(pool[max(0, variation) % pool.count])
    }

    /// The same for an answer whose band is `band`: never on a locked track, over drums the words name, or over a kit you chose for a
    /// song you keep.
    static func kit(for parts: [BackingPlan.Part], written: Set<String>, band: BackingPlan.Instruments, plan: BackingPlan, words: String, brief: BackingBrief, project: Project) -> String? {
        guard Build59Launch.current.genreInstruments, let drums = project.tracks.first(where: { $0.role == .drums }), drums.locked != true, brief.form == .free || RecordedKits.takesKit(drums),
              RecordedKits.soundWish(in: words) == nil, !InstrumentRequest.keepsSounds(words) else { return nil }
        // "Handpan with drums": a drummer's kit where the answer and the style name none, never the hands'. "World music, a drum kit" and "drums and a
        // tombak" have him also where the style is played by hand.
        if namesDrummer(words) {
            var his = RecordedKits.planWish(band.drums) == nil && [nil, .acoustic].contains(RecordedKits.genre(in: words))
            if let own = RecordedKits.backingWish(plan: band.drums, words: words), !RecordedKits.isPlayedWithSticks(own), case .kit(let id) = own {
                his = his || namesDrumSet(words) || !HandDrums.unheard(words, kit: id).isEmpty
            }
            return his ? drummerKit(words, variation: brief.variation) : nil
        }
        return kit(for: parts.map(\.rhythm), written: written, current: band.drums, picked: RecordedKits.planWish(plan.instruments?.drums) != nil, variation: brief.variation,
                   refused: InstrumentRequest.Refusals(words))
    }

    // MARK: Under a handpan

    /// The offline composer's drums under a handpan when the words name none: hands, not a drum kit's kick and backbeat. A verse and
    /// a chorus play two beats; "Try again" moves on to other hands.
    static let underHandpan: [(verse: String, chorus: String, kit: String)] = [
        (pulse, dumtak, "kit-hand-percussion"), (dumtak, "world-malfuf", HandDrums.kitID), (shaker, pulse, "kit-hand-percussion"), ("world-tombak", "world-maqsum", HandDrums.kitID),
        (dumtak, pulse, "kit-cajon"), ("world-malfuf", "world-saidi", HandDrums.kitID), (pulse, pulse, "kit-cajon"), ("world-maqsum", "world-tombak", HandDrums.kitID),
    ]

    /// The same under any other player, for a backing whose words name no style and no drums («подложка: пианино, 75 BPM, 4/4»).
    static let underAnyone: [(verse: String, chorus: String, kit: String)] = [
        (shaker, pulse, "kit-hand-percussion"), ("acoustic-ballad-brushes", "acoustic-ballad-brushes", "kit-brushes"), (pulse, cajon, "kit-cajon"), ("acoustic-downtempo", "acoustic-downtempo", "kit-brushes"),
    ]

    /// "Handpan with drums", «хэндпан и ударная установка», "kick drum and snare": a drummer on his kit plays, not the hands. "A soft beat", "quiet
    /// drums", percussion and the hand drums keep them.
    static func namesDrummer(_ text: String) -> Bool {
        let words = InstrumentRequest.words(text)
        // A hang drum and a frame drum are no drum kit.
        return !drumSet(words, taken: InstrumentRequest.readings(words).filter { !$0.entry.isKit || !RecordedKits.isPlayedWithSticks(.kit($0.entry.id)) }.map { $0.index..<($0.index + $0.length) }).isEmpty
    }
    /// Where the words name the drums of a kit; `taken`: the names of other instruments. "Kick drum" and «ударная установка» are one name, and «без
    /// ударной установки» refuses all of it.
    static func drumSet(_ words: [String], taken: [Range<Int>]) -> [Int] {
        func isDrum(_ index: Int) -> Bool { index >= 0 && kitWords.contains { words[index].hasPrefix($0) } }
        return words.indices.filter { index in
            guard isDrum(index), !isDrum(index - 1), !taken.contains(where: { $0.contains(index) }), !leavesOut(words, at: index) else { return false }
            let before = words[..<index].reversed().prefix(2).prefix { !InstrumentRequest.isPunctuation($0) && !InstrumentRequest.breaks.contains($0) }
            return !before.contains { word in light.contains { word.hasPrefix($0) } }
        }
    }
    /// The words leave out the drums at `index`, also at the end or in the middle of a list: "no harp, R&B, distorted bass or electronic beats", «не надо
    /// арфы, R&B и электронных битов».
    static func leavesOut(_ words: [String], at index: Int) -> Bool {
        if InstrumentRequest.negated(words, at: index) || isReplaced(words, at: index) { return true }
        func ends(_ word: String) -> Bool { [".", ";", "!", "?", "but", "with", "plus", "но", "а", "с", "со", "плюс"].contains(word) }
        let clause = (words[..<index].lastIndex(where: ends) ?? -1) + 1
        guard let refusal = words[clause..<index].firstIndex(where: InstrumentRequest.negations.contains), !InstrumentRequest.asksAfterAll.contains(words[refusal + 1]) else { return false }
        // "No vocals and a lo-fi beat" wants the beat.
        let joins = ["or", "nor", "and", "или", "ни", "и"], join = words[refusal..<index].last { InstrumentRequest.isPunctuation($0) || joins.contains($0) || ["a", "an", "the", "some"].contains($0) }
        return join.map(joins.contains) == true || ["ов", "ых", "их", "ой"].contains { words[index].hasSuffix($0) } || words[index...].prefix { !ends($0) }.contains { ["or", "nor", "или", "ни"].contains($0) }
    }
    /// "A darbuka instead of the drum kit", "swap the rock drums for a cajon", «замени установку на дарбуку»: the drums at `index` give way to others.
    /// The first name after the word that says so, and no other: «вместо барабанов дарбука».
    static func isReplaced(_ words: [String], at index: Int) -> Bool {
        for place in (max(0, index - 4)..<index).reversed() {
            let word = words[place]
            if ["instead", "вместо"].contains(word) || (word == "than" && place > 0 && words[place - 1] == "rather") || ["replac", "swap", "chang", "замен", "смени", "помен"].contains(where: { word.hasPrefix($0) }) { return true }
            if InstrumentRequest.isPunctuation(word) || ["with", "for", "to", "by", "and", "but", "на", "с", "со", "и", "но"].contains(word) || InstrumentRequest.names(words, at: place) { return false }
        }
        return false
    }
    /// "Drum kit", «ударная установка», "kick and snare": a drum set named as one, not only "drums". A cajón the answer picked is none.
    static func namesDrumSet(_ text: String) -> Bool {
        let words = InstrumentRequest.words(text)
        return drumSet(words, taken: []).contains { index in
            let next = index + 1 < words.count ? words[index + 1] : ""
            return !["drum", "барабан", "ударн"].contains { words[index].hasPrefix($0) } || ["kit", "kits", "set"].contains(next) || next.hasPrefix("установк")
        }
    }
    private static let kitWords = ["drum", "snare", "kick", "hihat", "hi-hat", "cymbal", "барабан", "ударн", "бочк", "тарелк", "хай-хэт", "хайхэт", "установк"]
    private static let light = ["soft", "light", "quiet", "gentle", "subtle", "hand", "мягк", "легк", "тих", "нежн", "негромк", "ручн"]
    /// One of his kits, by turns and none the words leave out; loud words want the hard-hitting ones.
    static func drummerKit(_ words: String, variation: Int) -> String? {
        let refused = InstrumentRequest.Refusals(words)
        let kits = (StyleForms.energy(for: words) > 0.5 ? ["kit-rock", "kit-studio"] : ["kit-studio", "kit-brushes", "kit-rock"]).filter { InstrumentCatalog.entry($0).map(refused.covers) == false }
        return kits.isEmpty ? nil : kits[max(0, variation) % kits.count]
    }

    static func soften(_ plan: BackingPlan, words: String, genre: BeatPreset.Genre, profile: MusicStyleProfile?, brief: BackingBrief, project: Project) -> BackingPlan {
        guard genre == .acoustic, plan.sections.contains(where: { BeatPreset.preset($0.rhythm) != nil }) else { return plan }
        var plan = plan
        func chorus(_ index: Int) -> Bool { RulesBackingComposer.role(of: plan.sections[index].name) == .chorus }
        let named = RecordedKits.soundWish(in: words), variation = max(0, brief.variation)
        let pan = project.scale?.layout != nil || namesHandpan(words), drummer = named == nil && namesDrummer(words)
        // Never on hands the words leave out ("handpan, no cajon").
        let refused = InstrumentRequest.Refusals(words), sets = (pan ? underHandpan : underAnyone).filter { InstrumentCatalog.entry($0.kit).map(refused.covers) != true }
        if named == nil, !drummer, !sets.isEmpty, RecordedKits.valid(plan.instruments?.drums) == nil, pan || (OwnInstrument.isBacking(words) && StyleBand.band(for: words) == nil) {
            let set = sets[variation % sets.count]
            for index in plan.sections.indices where BeatPreset.preset(plan.sections[index].rhythm) != nil { plan.sections[index].rhythm = chorus(index) ? set.chorus : set.verse }
            plan.instruments = plan.instruments ?? BackingPlan.Instruments()
            plan.instruments?.drums = set.kit
            return plan
        }
        // "A shaker and a guitar": the shaker alone.
        if HandDrums.namesOnlyShaker(words) {
            for index in plan.sections.indices where BeatPreset.preset(plan.sections[index].rhythm) != nil { plan.sections[index].rhythm = shaker }
            return plan
        }
        // The kit the words name, else the one of their style.
        var kit = StyleBand.lineup(words: words, plan: plan.instruments, project: project, lead: .none, profile: profile, variation: UInt64(variation) &+ UInt64(min(4, brief.recent.count)),
                                   recent: brief.recent, unnamedBand: true).instruments.drums
        if case .kit(let id)? = named { kit = id }
        if drummer, kit.map(hands.contains) != false {
            kit = drummerKit(words, variation: variation)
            plan.instruments = plan.instruments ?? BackingPlan.Instruments()
            plan.instruments?.drums = kit
        }
        // A rock or a soul ballad keeps its drummer, and so does a song with a beat of his in another part: an easy one in place of a hand's.
        if kit.map(hands.contains) == false || plan.sections.contains(where: { BeatPreset.preset($0.rhythm) != nil && !ids.contains($0.rhythm) }) {
            for index in plan.sections.indices where ids.contains(plan.sections[index].rhythm) { plan.sections[index].rhythm = "acoustic-downtempo" }
            return plan
        }
        // Drums the words ask for are heard, and a chorus is never thinner than its verse: a shaker alone plays under a verse at most, on a kit whose shaker is heard.
        let full = plan.sections.contains { $0.rhythm == cajon } ? pulse : cajon, beat = named != nil || InstrumentRequest.asksForBeat(words) || kit.map { kits[shaker]?.contains($0) != true } == true
        for index in plan.sections.indices where plan.sections[index].rhythm == shaker && (beat || chorus(index)) { plan.sections[index].rhythm = full }
        return plan
    }
}
