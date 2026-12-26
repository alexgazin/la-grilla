import Foundation

// MARK: - 84 · Hand drums

/// 84 · "Fretless bass, Iranian tombak, bowed tension, late kanun": the request played house and pop steps on a rock kit. Three
/// lists knew a few of the drums' names each, and none of them chose a beat. One list (`match`) now reads the names in both
/// languages; a drum it finds puts the recorded darbuka and frame drums on the drum track (`kitID`), gives every part that has a
/// beat a cycle of these drums (`write`), and the cycle is played by hand (`perform`): other strokes in every bar, a turn at the
/// end of a phrase, a roll into the next part, never the same two bars in a loop. The tabla's cycles are played the same way.
enum HandDrums {
    static let kitID = "kit-frame-drums", tablaID = "kit-tabla", percussionID = "kit-hand-percussion"

    /// The drums people name. Each is played on its own pads of the kit (`strokes(_:drums:)`).
    enum Drum: String, CaseIterable, Sendable {
        case tombak, darbuka, frame, daf, riq, bodhran

        /// Its name in a note.
        var title: String {
            switch self {
            case .tombak: NSLocalizedString("tombak", comment: "Drum name in a note")
            case .darbuka: NSLocalizedString("darbuka", comment: "Drum name in a note")
            case .frame: NSLocalizedString("frame drum", comment: "Drum name in a note")
            case .daf: NSLocalizedString("daf", comment: "Drum name in a note")
            case .riq: NSLocalizedString("riq", comment: "Drum name in a note")
            case .bodhran: NSLocalizedString("bodhran", comment: "Drum name in a note")
            }
        }
    }

    // MARK: Names

    /// A key of five letters or more may start a longer word («дарбукой»); a shorter one is the whole word.
    static let names: [(drum: Drum, keys: [String])] = [
        (.tombak, ["tombak", "tonbak", "tombac", "dombak", "dombac", "donbak", "zarb", "томбак", "тонбак", "домбак", "зарб", "зарба", "зарбе", "зарбом", "зарбу"]),
        (.darbuka, ["darbuka", "darbouka", "darabuka", "derbouka", "derbake", "derbakk", "doumbek", "dumbek", "doumbec", "dumbelek", "toubeleki", "toumbeleki", "tumbeleki", "дарбук", "дарабук", "дербук", "думбек", "думбелек", "тубелек",
                    "udu", "udus", "уду"]),
        (.daf, ["daf", "dafs", "doira", "dayereh", "даф", "дафа", "дафу", "дафе", "дафом", "дафы", "дойра", "дойру", "дойре", "дойрой", "дойры", "бубен", "бубна", "бубну", "бубном", "бубне", "бубны", "бубнов", "бубнами"]),
        (.frame, ["bendir", "бендир", "framedrum", "фреймдрам"]),
        (.riq, ["riq", "riqq"]),
        (.bodhran, ["bodhran", "bodhrán", "боуран", "бойран", "бодран"]),
    ]
    /// Two-word names: the starts of both words.
    static let phrases: [(drum: Drum, first: [String], second: [String])] = [
        (.frame, ["frame", "рамочн", "рамн", "фрейм", "shaman", "шаманск"], ["drum", "барабан", "бубен", "бубн", "драм"]),
        (.darbuka, ["goblet", "кубков", "hand", "ручн"], ["drum", "барабан"]),
        (.tombak, ["persian", "iranian", "персидск", "иранск"], ["percuss", "drum", "перкусс", "барабан", "ударн"]),
        (.darbuka, ["arab", "turkish", "eastern", "oriental", "арабск", "турецк", "восточн", "ближневосточн"], ["percuss", "drum", "перкусс", "барабан", "ударн"]),
    ]
    /// «Рик» is a first name too ("Рик Рубин"): a drum only where the phrase ends or goes on to another thing, beside an instrument (`isOther`).
    static let rik: Set<String> = ["рик", "рика", "рику", "рике", "риком"], afterRik: Set<String> = ["", "и", "с", "со", "или", "плюс", "на", "в", "под"]

    /// The hand drum at this word and how many words its name takes.
    static func match(_ word: String, next: String) -> (drum: Drum, length: Int)? {
        for (drum, first, second) in phrases where first.contains(where: { $0 == "hand" ? word == $0 : word.hasPrefix($0) }) && second.contains(where: { next.hasPrefix($0) }) { return (drum, 2) }
        if rik.contains(word) { return afterRik.contains(next) ? (.riq, 1) : nil }
        if tambourines.contains(word) { return (.riq, 1) }
        // «Бубенцы» are sleigh bells.
        if word.hasPrefix("бубенц") || word.hasPrefix("бубенч") { return nil }
        if let drum = names.first(where: { entry in entry.keys.contains { word == $0 || ($0.count > 4 && word.hasPrefix($0)) } })?.drum { return (drum, 1) }
        // "Frame-drum", «фрейм-драм»: a name of two words with a hyphen.
        let parts = word.split(separator: "-", maxSplits: 1).map(String.init)
        return parts.count == 2 ? match(parts[0], next: parts[1]).flatMap { $0.length == 2 ? ($0.drum, 1) : nil } : nil
    }

    /// Congas, bongos and a shaker are recorded too, but "congas and piano" had no drums, and with a beat it had the band's rock kit.
    static let congas: Set<String> = ["conga", "congas", "bongo", "bongos", "конга", "конги", "конгу", "конге", "конгой", "конгами", "конгах", "конг", "бонго", "бонги", "бонгами",
                                      "timbale", "timbales", "тимбалес", "castanet", "castanets", "кастаньеты", "кастаньет", "кастаньетами", "кастаньетах", "кастаньетам", "pandeiro", "pandeiros", "пандейро", "пандейру"]   // 84: the last by the nearest (`MissingSounds`)
    static let shakers: Set<String> = ["maraca", "maracas", "маракас", "маракаса", "маракасы", "маракасов", "маракасами", "caxixi", "shekere", "shaker", "shakers", "шейкер", "шейкера", "шейкеру", "шейкером", "шейкере", "шейкеры", "шейкеров", "шейкерами"]

    /// A tambourine is the riq of these recordings. "Tambourine and guitar" had no drums and no word about it, «бубен и гитара» had.
    static let tambourines: Set<String> = ["tambourine", "tambourines", "tamborine", "tambourin", "тамбурин", "тамбурина", "тамбурину", "тамбурином", "тамбурине", "тамбурины", "тамбуринов", "тамбуринами"]
    /// Whether a style, a beat or another kit of the words brings its own drums: a tambourine beside them is one more sound, and there is one drum track.
    private static func bringsDrums(_ words: [String], _ found: [InstrumentRequest.Reading]) -> Bool {
        found.contains { !$0.negated && $0.entry.isKit && !tambourines.contains(words[$0.index]) } || words.contains(where: InstrumentRequest.isBeatWord) || StyleBand.exact(words) != nil
            || RulesBackingComposer.styleWords.contains { $0.names.contains { RulesBackingComposer.includes(words, key: $0) } }
    }

    /// 84 · Words that only look like a drum or an instrument of the East, by the words beside them: "Arabic drum and bass", "Persian drum machine",
    /// «в духе Рик и Морти», «песня для Рика», «Кинг Конг», «в канун зимы», «кора дуба», "12 string players", "from piano to forte".
    static func isOther(_ words: [String], at index: Int) -> Bool {
        func at(_ place: Int) -> String { words.indices.contains(place) ? words[place] : "" }
        func ends(_ word: String) -> Bool { word.isEmpty || InstrumentRequest.isPunctuation(word) || InstrumentRequest.breaks.contains(word) || InstrumentRequest.alternatives.contains(word) }
        /// Another drum or an instrument: «рик и дарбука», «хэндпан с риком».
        func isThing(_ place: Int) -> Bool { !at(place).isEmpty && !rik.contains(at(place)) && (InstrumentRequest.isBeatWord(at(place)) || InstrumentWords.match(at(place), next: at(place + 1)) != nil) }
        let word = words[index], before = at(index - 1), next = at(index + 1), after = at(index + 2)
        if rik.contains(word) {
            let played = ["на", "соло", "только", "без"].contains(before)
            return words.count > 1 && !played && !isThing(index - 1) && !(ends(before) && (isThing(index - 2) || isThing(index + 1) || (ends(next) && isThing(index + 2))))
        }
        switch word {
        case "конг": return before == "кинг"
        case "piano", "пиано": return ["to", "and", "до", "и"].contains(next) && ["forte", "форте", "fortissimo", "фортиссимо"].contains(after)
        case "кора", "коры", "кору", "коре", "корой": return !ends(next) && !["на", "под", "соло", "игра", "вед", "звуч"].contains { next.hasPrefix($0) } && !isThing(index + 1)
        case "12", "twelve": return next == "strings" ? !["guitar", "electric", "acoustic"].contains { after.hasPrefix($0) } : next == "string" && ["player", "musician", "orchest", "ensemble", "section", "part"].contains { after.hasPrefix($0) }
        // «Песня о ней», «к ней», «о нем и ней»: she; the flute stands without such a word.
        case "ней": return ["о", "об", "обо", "к", "ко", "с", "со", "в", "во", "на", "при", "по", "за", "перед", "под", "над", "между"].contains(before) || (before == "и" && !isThing(index - 2))
        case _ where word.hasPrefix("канун"): return before == "в" && !ends(next)
        // A jazz orchestra is a big band: no strings.
        case _ where word.hasPrefix("orchestra") || word.hasPrefix("оркестр"): return ["jazz", "джаз", "эстрадн"].contains { before.hasPrefix($0) }
        default:
            guard phrases.suffix(2).contains(where: { $0.first.contains { word.hasPrefix($0) } }), next.hasPrefix("drum") else { return false }
            // "Drum & bass" has lost its "&" here.
            let bass = after == "bass" ? index + 2 : index + 3
            return next.hasSuffix("bass") || ["machine", "kit", "set"].contains { after.hasPrefix($0) } || (next == "drum" && ["and", "n", "bass"].contains(after) && at(bass) == "bass" && !["guitar", "line"].contains { at(bass + 1).hasPrefix($0) })
        }
    }

    /// The recordings a hand drum's name stands for; «с таблой» is the one form of the tabla the word list lacks.
    static func instrument(_ word: String, next: String) -> (entry: InstrumentEntry, length: Int)? {
        if word == "таблой" { return InstrumentCatalog.entry(tablaID).map { ($0, 1) } }
        if congas.contains(word) || shakers.contains(word) { return InstrumentCatalog.entry(percussionID).map { ($0, 1) } }
        guard let drum = match(word, next: next) else { return nil }
        return InstrumentCatalog.entry(kitID).map { ($0, drum.length) }
    }

    /// A kit played by hand.
    static func isHand(_ id: String) -> Bool { SoftBeats.hands.contains(id) || id == tablaID }

    /// The hand drums the words want, in their order; empty when they name none, only refuse them, or name another kit first.
    static func named(in text: String) -> [Drum] {
        let words = InstrumentRequest.words(text), kits = InstrumentRequest.readings(words).filter { !$0.negated && $0.entry.isKit }
        guard kits.first?.entry.id == kitID else { return [] }
        var found: [Drum] = []
        for reading in kits where reading.entry.id == kitID {
            let next = reading.index + 1 < words.count && !InstrumentRequest.isPunctuation(words[reading.index + 1]) ? words[reading.index + 1] : ""
            let drum = match(words[reading.index], next: next)?.drum ?? .darbuka
            if !found.contains(drum) { found.append(drum) }
        }
        return found
    }

    /// Whether the parts play the tabla: the words name it or its music, and no other kit first ("sitar and a tombak": the tombak). "Indian raga,
    /// no tabla" and "anything but a tabla" have none.
    static func asksForTabla(_ text: String) -> Bool {
        let kits = InstrumentRequest.readings(InstrumentRequest.words(text)).filter(\.entry.isKit)
        if let kit = kits.first(where: { !$0.negated }) { return kit.entry.id == tablaID }
        // "Drum kit and tabla", "Indian music with a drum kit": the drummer plays (`settled`).
        return !kits.contains { $0.entry.id == tablaID } && BeatPreset.asksForTabla(text) && unheard(text, kit: nil).isEmpty && !SoftBeats.namesDrumSet(text) && !isGuestSitar(text)
    }

    /// "A hip-hop beat with a sitar", «психоделический рок с ситаром»: the style keeps its own beat, the sitar alone brings no tabla there. Indian, world
    /// and acoustic music have one with it.
    private static func isGuestSitar(_ text: String) -> Bool {
        let words = RulesBackingComposer.positiveGenreWords(text), rest = words.filter { word in !["sitar", "ситар"].contains { word.hasPrefix($0) } }
        guard rest.count < words.count, let style = StyleBand.exact(words), style.band.id != "indian" else { return false }
        let others = rest.joined(separator: " ")
        return !BeatPreset.asksForTabla(others) && ![.acoustic, .world].contains(RulesBackingComposer.genre(for: others))
    }

    /// The band beside these drums, a kanun or an oud, and of Persian, Arabic and Turkish music: also in a ballad or beside a handpan,
    /// never in place of another style the words name ("Arabic trap", "Celtic song with a frame drum").
    static func band(for text: String) -> StyleBand.Band? {
        if let style = StyleBand.style(text), style.id != "ballad" { return style.id == StyleBand.nearEast.id ? style : nil }
        let genre = RecordedKits.genre(in: text)
        guard genre == nil || genre == .acoustic || genre == .world else { return nil }
        // A bodhran without a word on the style is Irish music.
        if named(in: text).first == .bodhran { return StyleBand.style("celtic") }
        let words = RulesBackingComposer.positiveGenreWords(text)
        let eastern = words.indices.contains { index in StyleBand.nearEastWords.contains { StyleBand.starts(Array(words[index...]), key: $0) } }
        return eastern || MissingSounds.namesEast(text) || (genre == .world && !named(in: text).isEmpty) ? StyleBand.nearEast : nil
    }

    /// The words name a shaker and neither other drums nor a beat.
    static func namesOnlyShaker(_ text: String) -> Bool {
        let words = InstrumentRequest.words(text)
        return InstrumentRequest.readings(words).contains { !$0.negated && shakers.contains(words[$0.index]) } && !InstrumentRequest.asksForBeat(text)
    }

    /// What the words mean once they are all read. «Табла, баян»: the bayan is the tabla's own low drum there, no accordion. A shaker
    /// beside other drums is one of their sounds, not the song's kit.
    static func settled(_ found: [InstrumentRequest.Reading], in words: [String]) -> [InstrumentRequest.Reading] {
        var found = found
        found.removeAll { $0.negated && MissingSounds.takesNothingAway(words, at: $0.index) }
        // "No tombak, a darbuka": the kit that plays both is wanted.
        let wanted = Set(found.filter { !$0.negated }.map(\.entry.id))
        found.removeAll { $0.negated && MissingSounds.alike.contains($0.entry.id) && wanted.contains($0.entry.id) }
        if found.contains(where: { !$0.negated && $0.entry.id == tablaID }) { found.removeAll { $0.entry.id == "accordion" && words[$0.index].hasPrefix("баян") } }
        if found.contains(where: { !$0.negated && $0.entry.isKit && !shakers.contains(words[$0.index]) }) { found.removeAll { shakers.contains(words[$0.index]) } }
        if found.contains(where: { !$0.negated && tambourines.contains(words[$0.index]) }), bringsDrums(words, found) { found.removeAll { tambourines.contains(words[$0.index]) } }
        // "Drum kit and darbuka", "a lo-fi beat with congas": the song has one drum track. The drummer plays it, and a note names the hand drum (`unheard`).
        func gives(_ reading: InstrumentRequest.Reading) -> Bool { !reading.negated && isHands(reading.entry) && !OwnInstrument.plays(words, at: reading.index, length: reading.length) }
        if found.contains(where: gives), wantsDrummerToo(words, found) { found.removeAll(where: gives) }
        return found
    }

    private static func isHands(_ entry: InstrumentEntry) -> Bool { entry.isKit && !RecordedKits.isPlayedWithSticks(.kit(entry.id)) }

    /// Beside the hand drums of `found` the words want a drummer's kit ("drum kit", «ударная установка», a snare, "congas and drums") or a style's own
    /// beat ("a lo-fi beat", «рок-барабаны»).
    private static func wantsDrummerToo(_ words: [String], _ found: [InstrumentRequest.Reading]) -> Bool {
        if found.contains(where: { !$0.negated && $0.entry.isKit && !isHands($0.entry) && !SoftBeats.isReplaced(words, at: $0.index) }) { return true }
        func starts(_ index: Int, _ stems: [String]) -> Bool { words.indices.contains(index) && stems.contains { words[index].hasPrefix($0) } }
        func joins(_ index: Int) -> Bool { words.indices.contains(index) && ["and", "plus", "и", "плюс"].contains(words[index]) }
        let taken = found.map { $0.index..<($0.index + $0.length) }
        // "Udu drum and handpan", "conga drums": the drum just named.
        let itself = Set(found.filter { !$0.negated && isHands($0.entry) }.map { $0.index + $0.length })
        if SoftBeats.drumSet(words, taken: taken).contains(where: { index in
            !itself.contains(index) && (!starts(index, ["drum", "барабан", "ударн"]) || starts(index, ["drumkit", "drumset", "drum-"]) || starts(index + 1, ["kit", "set", "machine", "установк", "машин"]) || joins(index - 1) || joins(index + 1))
        }) { return true }
        // A style's name right before the beat, in the words of the style reader; a style played by hand brings no other kit.
        let list = RulesBackingComposer.positiveGenreWords(words.joined(separator: " "))
        func isWanted(_ beat: String) -> Bool { words.indices.contains { words[$0].hasSuffix(beat) && !SoftBeats.leavesOut(words, at: $0) } }
        return list.indices.contains { index in
            guard index > 0, InstrumentRequest.isBeatWord(list[index]) else { return false }
            return isWanted(list[index]) && (["breakbeat", "брейкбит", "808", "909"].contains { list[index].hasPrefix($0) } || (1...min(3, index)).contains { length in
                guard let style = StyleBand.named(in: Array(list[(index - length)..<index])).first, style.length == length else { return false }
                return RecordedKits.isPlayedWithSticks((style.band.kit ?? style.genre.flatMap(RecordedKits.kit(for:))).map(RecordedKits.Wish.kit))
            })
        }
    }

    /// The hand drums the words want that the song's one drum track (`kit`) does not play.
    private static func besides(_ text: String, kit: String?) -> [(entry: InstrumentEntry, drum: Drum?)] {
        let words = InstrumentRequest.words(text)
        return words.indices.compactMap { index in
            guard !InstrumentRequest.isPunctuation(words[index]), !shakers.contains(words[index]) else { return nil }
            let next = index + 1 < words.count && !InstrumentRequest.isPunctuation(words[index + 1]) ? words[index + 1] : ""
            guard let named = InstrumentWords.match(words[index], next: next), isHands(named.entry), named.entry.id != kit,
                  !OwnInstrument.plays(words, at: index, length: named.length), !MissingSounds.isRefused(words, at: index), !SoftBeats.leavesOut(words, at: index) else { return nil }
            return (named.entry, match(words[index], next: next)?.drum)
        }
    }
    /// Their names, once each.
    static func unheard(_ text: String, kit: String?) -> [String] {
        besides(text, kit: kit).reduce(into: []) { names, named in
            let name = named.drum?.title ?? named.entry.localizedTitle
            if !names.contains(name) { names.append(name) }
        }
    }
    /// The words want one of these drums (`Drum`), also where a drummer's kit leaves it out ("add drums and a tombak").
    static func wants(_ text: String) -> Bool {
        if !named(in: text).isEmpty { return true }
        let words = InstrumentRequest.words(text)
        return words.indices.contains { match(words[$0], next: $0 + 1 < words.count ? words[$0 + 1] : "") != nil } && besides(text, kit: nil).contains { $0.drum != nil }
    }
    /// The track builder shows no notes, so a hand drum named beside a style's beat plays there in its place ("make a house groove with a darbuka").
    static func ofDraft(_ words: String) -> Wish? {
        guard InstrumentRequest.plan(words)?.drums == nil, !SoftBeats.namesDrummer(words), let named = besides(words, kit: nil).first else { return nil }
        return Wish(kit: named.entry.id, drums: [named.drum ?? .darbuka])
    }

    /// The words leave out this drum by its name ("no tombak").
    static func refuses(_ drum: Drum, in words: [String]) -> Bool { words.indices.contains { match(words[$0], next: "")?.drum == drum && MissingSounds.isRefused(words, at: $0) } }

    // MARK: What a song plays

    /// The song's kit of hand drums and the drums played on it.
    struct Wish: Equatable, Sendable {
        var kit: String
        var drums: [Drum] = []
        /// The words name them; else only the answer picked the kit or its cycles.
        var named = true
    }

    /// The hand drums of a song: what the words name, else the kit the answer picked, else the cycles its parts play; nil leaves
    /// the drums to the style.
    static func wish(words: String, picked: String?, rhythms: [String]) -> Wish? {
        let drums = named(in: words)
        if !drums.isEmpty { return Wish(kit: kitID, drums: drums) }
        if asksForTabla(words) { return Wish(kit: tablaID) }
        guard InstrumentRequest.plan(words)?.drums == nil else { return nil }
        if case .kit(let id)? = RecordedKits.planWish(picked) {
            let asked = InstrumentRequest.words((picked ?? "").replacingOccurrences(of: "-", with: " "))
            let drum = asked.indices.lazy.compactMap { match(asked[$0], next: $0 + 1 < asked.count ? asked[$0 + 1] : "")?.drum }.first
            return id == kitID ? Wish(kit: kitID, drums: [drum ?? .darbuka], named: false) : id == tablaID ? Wish(kit: tablaID, named: false) : nil
        }
        guard let own = rhythms.first(where: isOwn) else { return nil }
        return own.hasPrefix("tabla-") ? Wish(kit: tablaID, named: false) : Wish(kit: kitID, drums: [.darbuka], named: false)
    }

    /// The beats written for the frame-drum kit. The first four are its own; the other two play on other kits too.
    static let beats = ["world-tombak", "world-maqsum", "world-malfuf", "world-saidi", "world-desert", "acoustic-frame-dumtak"]
    /// The world beats a kit of hand drums plays; none for any other kit.
    static func beats(on kit: String?) -> [BeatPreset] {
        switch kit { case tablaID: BeatPreset.library.filter(\.isTabla); case kitID: beats.prefix(5).compactMap(BeatPreset.preset); default: [] }
    }
    /// The kit of the song, for a part added to it.
    static func kit(of project: Project) -> String? { project.tracks.first { $0.role == .drums }?.studioSound }
    /// A cycle no kit of other pads should play, nor a groove of the library stand in for.
    static func isOwn(_ id: String) -> Bool { beats.prefix(4).contains(id) || id.hasPrefix("tabla-") }
    static func isCycle(_ id: String) -> Bool { cycles[id] != nil }

    /// A drum's own cycles, the one it is known for first.
    static func cycles(of drum: Drum) -> [String] {
        switch drum {
        case .tombak: ["world-tombak", "world-maqsum", "world-malfuf", "world-desert"]
        case .darbuka: ["world-maqsum", "world-saidi", "world-malfuf", "world-desert"]
        case .frame: ["world-malfuf", "world-tombak", "world-saidi", "world-maqsum"]
        case .daf: ["world-saidi", "world-malfuf", "world-maqsum", "world-tombak"]
        case .riq: ["world-malfuf", "world-maqsum", "world-saidi", "world-tombak"]
        // A reel's pulse, no cycle of the East; a full part plays its busier bars.
        case .bodhran: [SoftBeats.dumtak]
        }
    }

    /// A part's cycle: the verse and the chorus play two of the drum's cycles, a bridge a third, and another version moves on.
    static func beat(for drum: Drum, part name: String, variation: Int) -> String {
        let list = cycles(of: drum), place = switch RulesBackingComposer.role(of: name) { case .chorus: 1; case .bridge: 2; default: 0 }
        return list[(max(0, variation) + place) % list.count]
    }

    /// The cycles the offline composer turns to for the hand drums the words name, a tabla's nearest to the tempo first; empty without them.
    static func cycles(named words: String, bpm: Double) -> [BeatPreset] {
        guard let wish = wish(words: words, picked: nil, rhythms: []) else { return [] }
        guard wish.kit == tablaID else { return cycles(of: wish.drums.first ?? .darbuka).compactMap(BeatPreset.preset) }
        return beats(on: tablaID).sorted { RulesBackingComposer.fit($0.bpm, bpm) < RulesBackingComposer.fit($1.bpm, bpm) }
    }
    static func turn(_ cycles: [BeatPreset], _ variation: Int) -> BeatPreset? { cycles.isEmpty ? nil : cycles[max(0, variation) % cycles.count] }

    /// Gives every part that has a beat, also one the app does not know, one of the drums' own. The answer's hand-drum cycles stay;
    /// the soft beats these drums can play (`SoftBeats.kits`) stay too where only the answer picked the kit. 84: "Ballad Brushes" is not one of them.
    static func write(_ wish: Wish, in parts: inout [BackingPlan.Part], bpm: Double, variation: Int) {
        for index in parts.indices where parts[index].rhythm != "none" && !parts[index].rhythm.isEmpty {
            let rhythm = parts[index].rhythm
            if wish.kit == tablaID {
                if !rhythm.hasPrefix("tabla-") { parts[index].rhythm = BeatPreset.tabla(part: index, bpm: bpm) }
            } else if !beats.contains(rhythm) || wish.drums.first == .bodhran, wish.named || SoftBeats.kits[rhythm]?.contains(kitID) != true {
                parts[index].rhythm = beat(for: wish.drums.first ?? .darbuka, part: parts[index].name, variation: variation)
            }
        }
    }

    // MARK: Alone

    /// The words want the drums they name by themselves: "solo tabla", "cajon solo", «соло на табле», «только дарбука», «одна табла», "tabla, no other
    /// instruments", or a "drum solo". A tanpura they name may hum beside them; any other instrument makes a band.
    static func alone(_ text: String) -> Bool {
        let words = InstrumentRequest.words(text), wanted = InstrumentRequest.readings(words).filter { !$0.negated && $0.entry.id != TanpuraDrone.sound }
        guard !wanted.isEmpty else { return isDrumSolo(words) }
        guard wanted.allSatisfy(\.entry.isKit) else { return false }
        return InstrumentRequest.namesNobodyElse(words) || wanted.contains { reading in
            let before = words[..<reading.index].reversed().prefix { !InstrumentRequest.isPunctuation($0) }.prefix(3), after = reading.index + reading.length
            return before.contains { InstrumentRequest.onlyBefore.contains($0) || aloneBefore.contains($0) || $0.hasPrefix("сольн") }
                || (after < words.count && (InstrumentRequest.onlyAfter.contains(words[after]) || ["solo", "соло"].contains(words[after])))
        }
    }
    private static let aloneBefore: Set<String> = ["unaccompanied", "lone", "одна", "один", "одни", "одну", "одной", "одного", "одном"]

    /// "Drum solo", «соло на барабанах», "solo percussion": the whole request is a solo, and no kit is named. "A rock song with a drum solo" is a band's.
    private static func isDrumSolo(_ words: [String]) -> Bool {
        func isDrums(_ place: Int) -> Bool { words.indices.contains(place) && ["drum", "percuss", "барабан", "ударн", "перкусс"].contains { words[place].hasPrefix($0) } && !InstrumentRequest.negated(words, at: place) }
        guard let solo = words.indices.first(where: { index in
            guard ["solo", "соло"].contains(words[index]) || words[index].hasPrefix("сольн") else { return false }
            return isDrums(index - 1) || isDrums(index + 1) || (index + 1 < words.count && ["на", "on"].contains(words[index + 1]) && isDrums(index + 2))
        }) else { return false }
        let start = words[..<solo].lastIndex(where: InstrumentRequest.isPunctuation).map { $0 + 1 } ?? 0, end = words[solo...].firstIndex(where: InstrumentRequest.isPunctuation) ?? words.count
        guard !words[start..<solo].contains(where: ["with", "plus", "and", "then", "с", "со", "и", "потом"].contains),
              !words.contains(where: { word in ["song", "track", "tune", "band", "песн", "трек", "композиц", "групп"].contains { word.hasPrefix($0) } || NamedMusic.partWords.contains { StyleBand.starts([word], key: $0) } }) else { return false }
        let rest = (words[..<start] + words[end...]).joined(separator: " ")
        return StyleBand.style(rest) == nil && RulesBackingComposer.styleGenre(rest) == nil
    }

    /// Alone, the drums play from the first bar to the last: a part without a beat takes the next part's, the last one the one before.
    static func everywhere(_ parts: inout [BackingPlan.Part]) {
        func silent(_ part: BackingPlan.Part) -> Bool { part.rhythm == "none" || part.rhythm.isEmpty }
        let any = parts.last { !silent($0) }?.rhythm ?? SoftBeats.cajon
        for index in parts.indices where silent(parts[index]) { parts[index].rhythm = parts[index...].first { !silent($0) }?.rhythm ?? any }
    }

    /// The form's dressing lets the drums rest in some parts; alone they come back in all of them.
    static func wake(_ project: inout Project, beats: [String]) throws {
        for (section, beat) in zip(project.sections, beats) where section.backing?.rhythm ?? "none" == "none" {
            if let preset = BeatPreset.preset(beat) { try BackingEditor.placeRhythm(preset, at: .init(sectionID: section.id), in: &project, recordedKit: false) }
        }
    }

    /// The chords and the bass are written, but muted: nothing else plays, and one tap in the mixer brings them back. `own` melodies of
    /// the musician sound on, and a `drone` the words named. The next song is not muted (`AppMusic.cleared`).
    static func leaveAlone(_ project: inout Project, drone: Bool, own: Set<UUID>, repairs: inout [String]) {
        for index in project.tracks.indices where project.tracks[index].role != .drums && project.tracks[index].locked != true && !own.contains(project.tracks[index].id)
            && !(drone && project.tracks[index].studioSound == TanpuraDrone.sound) {
            project.tracks[index].mute = true
        }
        repairs.append(NSLocalizedString("The drums you named play without a band. Its tracks are muted; turn them on in the mixer.", comment: "AI repair"))
    }

    // MARK: Cycles

    /// A cycle the way a player turns it, a bar a line, sixteen steps: its bars from the plain one to the busiest, the bars that
    /// answer them where a cycle takes two, and the bars that lead into the next part.
    /// Frame-drum kit: D dum, T tek, K ka, S slap, t a light tek, k a light ka, r a quick roll.
    /// Tabla: D Dha, d Dhin, N Na, n soft Na, T Ti, t Te, K Ka, G Ge, g Ge with the glide of the bayan, U Tun, i Tin, u light Tu, r a roll.
    struct Cycle: Sendable { var bars: [String]; var answers: [String] = []; var ends: [String] }

    static let cycles: [String: Cycle] = [
        // Threes over the four: 3 3 3 3 2 2.
        "world-tombak": Cycle(bars: ["D..T..T..D..T.T.", "D.kT..T.kD.kT.T.", "D.kT.kT.kD.kT.Tk", "DkkTkkDkkTkkTkTk", "DkkT.kTkkDkkTkTk", "D.kT.kDrkT.kT.Tk"],
                              ends: ["D..T..T..DkTTkrr", "D.kD.kD.kT.kTkTk", "DkTkkDkTkkDkTkrr"]),
        "world-maqsum": Cycle(bars: ["D.T...T.D...T...", "D.T.k.T.D.k.T...", "D.T.kkT.D.kkT.kk", "D.TkktT.D.kkT.T.", "D.T.k.TkDkTkT.kk", "DkT.kkTkD.tkTktk"],
                              ends: ["D.T.kkT.TkTkTkrr", "DkTkTkDkTkTkDkTk", "D..T..D.T.kTTkTk"]),
        "world-malfuf": Cycle(bars: ["D..T..T.D..T..T.", "D..T.kT.D..T.kT.", "D.kT.kT.D.kT.kTk", "DkkTkkTkD.kTkkTk", "DkkTkkTkDkkTkktk"],
                              ends: ["D.kT.kT.TkTkTkrr", "D..T..T.DkkTkTrr", "DkkDkkTkkDkkTkTk"]),
        "world-saidi": Cycle(bars: ["D.T...D.D...T...", "D.T.k.D.D.k.T...", "D.T.kkD.D.kkT.kk", "D.T.k.DkDkktT.kk", "DkT.kkDkD.kkTkTk"],
                             ends: ["D.T.kkD.DkTkTkrr", "D..D..D.T.kTTkTk", "D.T..TD.T.TkTkTk"]),
        "world-desert": Cycle(bars: ["D..S..D...D.S...", "D..S.kD...DkS...", "D..S..D.k.D.S.k.", "D..S..D..kD.S.Sk", "D..D..D.kkDkS.Sk", "D.kS.kD.k.DkS.kk", "DkkS.kD.tkDkSktk"],
                              ends: ["D..S..D.T.kTTkTk", "D..D..DkTkTkTkrr", "D.kS.kD.DkSkTkTk"]),
        "acoustic-frame-dumtak": Cycle(bars: ["D...T.T.D...T...", "D...T.T.D.k.T.T.", "D...T.TkD..kT.T.", "D.k.T.TkD.k.T.k.", "D.kkT.T.D.k.T.kk", "D.kkT.TkD.kkT.Tk"],
                                       ends: ["D...T.T.D.TkTkTk", "D.k.T.TkT.TkTkrr", "D...T.TkD.kkTkTT"]),
        // Keherwa, eight beats a bar: Dha Ge Na Ti · Na Ka Dhin Na. The ends land a phrase played three times on the next downbeat.
        "tabla-keherwa": Cycle(bars: ["D.g.N.T.n.K.d.N.", "D.g.N.T.n.K.d.Nr", "D.N.g.T.N.K.d.N.", "D.gtN.T.n.KtdrN.", "D..gN.TtN.K.d.Nr", "d..N.gd..K.d.gN.", "DtTtg.N.nrKtd.Nr"],
                               ends: ["D.g.tKD..tKD..tK", "D.g.N.tKDrtKDrtK", "DtTtgtTtNrTtKrrr"]),
        // Tintal, sixteen beats in two bars: Dha Dhin Dhin Dha twice, then Dha Tin Tin Na · Na Dhin Dhin Dha.
        "tabla-tintal": Cycle(bars: ["D.d.g.D.D.d.d.D.", "D.d.d.DrD.g.d.D.", "D.dtg.D.DtTtd.D.", "DtTtg.DrD.d.dtD."],
                              answers: ["D.i.i.N.N.g.d.D.", "D.i.itNrN.d.g.D.", "D.i.iuN.NrNtg.D.", "DtTti.N.N.g.dtDr"],
                              ends: ["D.g.tKD..tKD..tK", "D.i.g.tKD.tKD.tK", "DtTtgtTtD.TtKtTr"]),
        "tabla-fusion": Cycle(bars: ["G.T.T.g.N.G.U.Tt", "G.TtTtg.N.GtU.Tt", "D.tTt.g.N.tGU.Tt", "G..tTtg.NtGtUtTt"],
                              answers: ["G.T.Tt.GN.g.U.Tt", "G..tg.TtN.GtU.gr", "G.TtTt.GN.GtUrg.", "D.TtKtg.NrGtUtgt"],
                              ends: ["G.g.tKD..tKD..tK", "G.g.N.tKDrtKDrtK", "DtTtgtTtNrTtUrrr"]),
    ]
    /// The last bar of a song: the cycle opens and rests on its low stroke.
    static let close = "D.T...T.D.......", tablaClose = "D.g.N.T.D......."

    // MARK: Strokes

    /// Strokes softer than the cycle itself. 85: the hand always plays them, quietly; it was the other way round, some left out and none quiet.
    static func isLight(_ step: Character, tabla: Bool) -> Bool { (tabla ? "tru" : "tkr").contains(step) }

    /// A stroke's pads and velocities. The kit's strong recordings start at velocity 89, so its strokes stay above it; the light ones lie
    /// 10 to 20 dB under them, in the soft recordings of the kit in the app and of its full pack.
    static func strokes(_ step: Character, drums: [Drum], tabla: Bool) -> [(pad: Int, velocity: Int)] {
        if tabla {
            return switch step {
            case "D": [(4, 112)]; case "d": [(7, 102)]; case "N": [(1, 104)]; case "n": [(13, 86)]; case "T": [(2, 86)]; case "t": [(10, 52)]
            case "K": [(5, 90)]; case "G": [(0, 104)]; case "g": [(6, 110)]; case "U": [(3, 98)]; case "i": [(15, 94)]; case "u": [(12, 52)]; case "r": [(14, 54)]
            default: []
            }
        }
        let skin = drums.contains(.frame) || drums.contains(.daf) || drums.contains(.bodhran), goblet = drums.contains(.tombak) || drums.contains(.darbuka) || drums.isEmpty
        let rings = drums.contains(.riq) || drums.contains(.daf)
        var hits: [(pad: Int, velocity: Int)]
        switch step {
        case "D": hits = skin ? [(0, goblet ? 110 : 102), (6, 116)] : [(0, 112)]
        case "T": hits = goblet || !skin ? [(5, 108)] : [(8, 118), (5, 92)]
        case "S": hits = goblet || !skin ? [(1, 118), (5, 98)] : [(8, 122), (5, 102)]
        case "K", "k": hits = goblet || !skin ? [(13, step == "K" ? 108 : 86)] : [(12, step == "K" ? 112 : 102)]
        case "t": hits = goblet || !skin ? [(5, 54)] : [(12, 100)]
        case "r": hits = goblet || !skin ? [(5, 54)] : [(12, 94)]
        default: hits = []
        }
        // The jingles of a riq or a daf sound with its strokes.
        if rings, "DTS".contains(step) { hits.append((11, step == "D" ? 92 : 104)) } else if rings, "Kk".contains(step) { hits.append((15, 84)) }
        return hits
    }

    // MARK: Playing

    /// The parts `perform` played and their patterns: the drummers' phrases, a drum-kit fill and a live groove leave them alone.
    struct Played: Equatable, Sendable { var sections = Set<UUID>(), patterns = Set<UUID>() }

    /// True when the part's drums are a cycle on its own kit: the song's energy and the session players leave its strokes alone.
    static func plays(_ section: Section, in project: Project) -> Bool {
        guard let track = project.tracks.first(where: { $0.role == .drums }), track.studioSound == kitID || track.studioSound == tablaID else { return false }
        return track.clips.contains { clip in
            clip.start == section.start && clip.muted != true && project.patterns.first(where: { $0.id == clip.patternID })?.template.map(isCycle) == true
        }
    }

    /// The track builder's draft with the cycles of the hand drums its words name in place of its house, hip-hop or jazz steps.
    static func play(in draft: inout Project, words: String, variation: Int, seed: UInt64) -> Played {
        guard let wish = wish(words: words, picked: nil, rhythms: []) ?? ofDraft(words), wish.kit == kitID || wish.kit == tablaID,
              let track = draft.tracks.first(where: { $0.role == .drums }), track.studioSound == wish.kit else { return Played() }
        for index in draft.sections.indices {
            var backing = draft.sections[index].backing ?? SectionBacking()
            backing.rhythm = wish.kit == tablaID ? BeatPreset.tabla(part: index, bpm: draft.bpm) : beat(for: wish.drums.first ?? .darbuka, part: draft.sections[index].name, variation: variation)
            draft.sections[index].backing = backing
        }
        return perform(&draft, drums: wish.drums, sections: Set(draft.sections.map(\.id)), seed: seed, draft: true)
    }

    /// Plays every part of `allowed` whose beat is a cycle of the kit on the drum track, over the part's whole length. The part keeps
    /// the beat's name. Parts you played or programmed, a session drummer's and a locked track stay as they are.
    static func perform(_ project: inout Project, drums: [Drum], sections allowed: Set<UUID>, seed: UInt64, draft: Bool = false, alone: Bool = false) -> Played {
        var played = Played()
        guard let track = project.tracks.firstIndex(where: { $0.role == .drums }), project.tracks[track].locked != true,
              let kit = project.tracks[track].studioSound, kit == kitID || kit == tablaID else { return played }
        let tabla = kit == tablaID
        for (index, section) in project.sections.enumerated() where allowed.contains(section.id) && section.length >= barTicks {
            guard let rhythm = section.backing?.rhythm, let cycle = cycles[rhythm], rhythm.hasPrefix("tabla-") == tabla,
                  draft || !BackingEditor.hasHandMadeDrums(project, sectionID: section.id),
                  !Arrangement.materialize(project, track: project.tracks[track], section: section).drums.isEmpty else { continue }
            if let players = section.backing?.players, !(players.drums?.isNeutral ?? true) || players.frozen?.contains(.drums) == true { continue }
            var pattern = Pattern(length: section.length)
            pattern.drums = part(cycle, bars: section.length / barTicks, energy: section.backing?.resolvedEnergy ?? .normal, drums: drums, tabla: tabla,
                                 alone: alone, last: index == project.sections.count - 1, dice: FeelDice(base: seed ^ (UInt64(index + 1) &* 0x9e37_79b9_7f4a_7c15)))
            pattern.template = rhythm
            BeatMachine.place(pattern, on: track, section: section, in: &project)
            if SoftBeats.ids.contains(rhythm) { SoftBeats.enter(index, in: &project) }
            played.sections.insert(section.id); played.patterns.insert(pattern.id)
            // The player's own turn leads into the next part: a drum-kit fill or a cymbal swell would cover it, and the tabla has no crash.
            if let transition = project.sections[index].transition, transition.stop == nil { project.sections[index].transition = SoftBeats.bare(transition, crash: !tabla) }
        }
        if !played.patterns.isEmpty { project.removeUnusedPatterns() }
        return played
    }

    /// The hits of one part: the plain cycle first, then other bars of it, busier in a dense part, plainer and softer in a calm one. A player
    /// `alone` turns more often and through all of them.
    static func part(_ cycle: Cycle, bars: Int, energy: SectionEnergy, drums: [Drum], tabla: Bool, alone: Bool = false, last: Bool, dice: FeelDice) -> [DrumEvent] {
        var hits: [DrumEvent] = []
        var before = ["", ""]
        func pick(_ list: [String], _ bar: Int, from: Int, to: Int, not: String) -> String {
            let choices = Array(list[min(from, list.count - 1)..<max(min(from, list.count - 1) + 1, min(to, list.count))]).filter { $0 != not }
            return choices.isEmpty ? list[0] : choices[Int(dice.unit(tick: bar, pitch: list.count, salt: 11) * Double(choices.count)) % choices.count]
        }
        for bar in 0..<bars {
            let turns = alone ? 0.7 : energy == .calm ? 0.0 : energy == .dense ? 0.55 : 0.3
            let list = bar % 2 == 1 && !cycle.answers.isEmpty ? cycle.answers : cycle.bars, side = bar % 2
            let ends = bar == bars - 1 && bars > 1 || (bar % 4 == 3 && dice.unit(tick: bar, pitch: 3, salt: 5) < turns)
            let steps: String
            if last, bar == bars - 1 { steps = tabla ? tablaClose : close }
            else if ends { steps = pick(cycle.ends, bar, from: 0, to: cycle.ends.count, not: before[side]) }
            else if bar < (cycle.answers.isEmpty ? 1 : 2) { steps = list[energy == .dense ? min(1, list.count - 1) : 0] }
            else {
                let low = energy == .dense || alone ? 1 : 0, high = energy == .calm && !alone ? max(2, (list.count + 1) / 2) : list.count
                steps = pick(list, bar, from: low, to: high, not: before[side])
            }
            before[side] = steps
            hits += self.bar(steps, at: bar, closing: ends, energy: energy, drums: drums, tabla: tabla, dice: dice)
        }
        return hits.sorted { $0.tick == $1.tick ? $0.pad < $1.pad : $0.tick < $1.tick }
    }

    /// One bar by hand: strong strokes close to the beat, light ones a little late, a roll that grows.
    private static func bar(_ steps: String, at bar: Int, closing: Bool, energy: SectionEnergy, drums: [Drum], tabla: Bool, dice: FeelDice) -> [DrumEvent] {
        let step = ppq / 4
        let level = energy == .calm ? -9 : energy == .dense ? 4 : 0
        var hits: [DrumEvent] = []
        for (n, mark) in steps.enumerated() where mark != "." && mark != "|" {
            let at = bar * barTicks + n * step, light = isLight(mark, tabla: tabla)
            let late = (light ? 6.0 : 0) + (n % 2 == 1 ? 8 : 0) + dice.signed(tick: at, pitch: 2, salt: 3) * (light ? 9 : 6)
            let grows = closing && n >= 8 ? (n - 12) * 2 : 0, accent = n == 0 ? 6 : n % 4 == 0 ? 2 : 0
            let touch = Int((dice.signed(tick: at, pitch: 4, salt: 6) * (light ? 9 : 5)).rounded())
            for (place, hit) in strokes(mark, drums: drums, tabla: tabla).enumerated() {
                let floor = hit.velocity >= 89 && !tabla ? 89 : light ? 32 : tabla ? 40 : 60
                let velocity = max(floor, min(127, hit.velocity + level + grows + accent + touch))
                let tick = max(0, at + Int(late.rounded()) + place * 4)
                hits.append(DrumEvent(tick: tick, pad: hit.pad, velocity: velocity))
                if mark == "r", !tabla { hits.append(DrumEvent(tick: tick + step / 2, pad: hit.pad, velocity: min(127, velocity + 6))) }
            }
        }
        // A riq keeps the eighths under a dense part of darbukas and frame drums; a tombak plays alone.
        if !tabla, energy == .dense, !drums.contains(.tombak), !closing {
            for n in stride(from: 2, to: 16, by: 4) {
                let at = bar * barTicks + n * step
                hits.append(DrumEvent(tick: at + 6 + Int((dice.signed(tick: at, pitch: 8, salt: 9) * 6).rounded()), pad: 11, velocity: 92 + Int(dice.unit(tick: at, pitch: 9, salt: 1) * 14)))
            }
        }
        return hits
    }
}
