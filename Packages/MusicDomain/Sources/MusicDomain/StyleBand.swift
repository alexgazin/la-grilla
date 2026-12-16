import Foundation

// MARK: - 65 · The band a style plays

/// Who plays a style: the instrument on the chords, the bass, an optional lead or counter-line and
/// the drum kit or percussion, from the request's words (a style a musician names: "bossa nova",
/// «рок-баллада», "folk with acoustic guitar", else the genre `RecordedKits.genre(in:)` reads).
///
/// Tester feedback on build 64: "it only writes drums and keys". The backing composer kept the new
/// song's studio piano on the chords and the classic bass sound on the bass track whenever Claude
/// answered "" (its instructions asked for "" unless the musician named a sound) and the offline
/// composer named only the instruments in the words; no style ever got a lead. The table fills the
/// tracks a plan leaves alone (`lineup`), so the band fits the style, while what the musician says
/// wins: the instruments they name, "only piano", "no drums", "no bass", a locked track, a handpan
/// scale, and "keep my sounds".
///
/// Only catalog ids that play from the app itself (a core recording in the IPA) are used, checked
/// when the table is read (`available`); electronic styles play the built-in synths
/// (`SynthPatch.presets`, as loops and the arpeggiator do), which need no recording.
public enum StyleBand {
    /// A sound for a melodic role: a catalog instrument, or a built-in synth preset by name.
    public enum Sound: Equatable, Sendable {
        case instrument(String)
        case synth(String)
    }

    /// One style's band. Each role lists sounds in order of preference: the first the catalog can
    /// play and the musician does not refuse is used.
    public struct Band: Equatable, Sendable {
        /// The style's id ("bossa", "rock-ballad", or a genre's raw value).
        public let id: String
        public let chords: [Sound]
        public let bass: [Sound]
        /// Empty: the style wants no lead.
        public let lead: [Sound]
        /// A drum kit or percussion id; nil leaves the kit to the beat and the words (`RecordedKits`).
        public let kit: String?
        /// False for styles played without drums (classical).
        public let beat: Bool
        /// The genre the offline composer plays when the words name none (flamenco: acoustic).
        public let genre: BeatPreset.Genre?
        /// A loose word ("epic", "cinematic") that gives way to a genre the words also name ("epic trap").
        let yields: Bool

        init(_ id: String, chords: [Sound], bass: [Sound], lead: [Sound] = [], kit: String? = nil, beat: Bool = true, genre: BeatPreset.Genre? = nil,
             yields: Bool = false) {
            self.id = id; self.chords = chords; self.bass = bass; self.lead = lead; self.kit = kit; self.beat = beat; self.genre = genre; self.yields = yields
        }
    }

    // MARK: The table

    static func i(_ id: String) -> Sound { .instrument(id) }
    static let pad = Sound.synth("Warm pad"), synthBass = Sound.synth("Synth bass"), pluck = Sound.synth("Pluck"), softLead = Sound.synth("Soft lead")

    /// Styles the genres do not tell apart, most specific first. A key is a phrase of whole words;
    /// a word ending in "*" may start a longer word («баллад*»: «баллада», «балладу»).
    static let styles: [(keys: [String], band: Band)] = [
        (["rock ballad", "power ballad", "рок баллад*"],
         Band("rock-ballad", chords: [i("electric-clean")], bass: [i("bass-vintage"), i("bass-finger")], lead: [i("strings-ensemble"), i("violins")], kit: "kit-rock")),
        (["jazz trio", "piano trio", "джаз* трио"],
         Band("jazz-trio", chords: [i("grand-steinway"), i("upright-piano"), i("piano-v2")], bass: [i("upright-pizz"), i("contrabass")], kit: "kit-brushes")),
        (["big band", "swing band", "swing jazz", "биг бэнд", "биг бенд", "бигбэнд"],
         Band("big-band", chords: [i("grand-steinway"), i("piano-v2")], bass: [i("upright-pizz")], lead: [i("brass-section"), i("trumpet")], kit: "kit-brushes", genre: .jazz)),
        (["bossa*", "босса*", "боссанов*", "samba", "самб*", "brazil*", "бразил*"],
         Band("bossa", chords: [i("nylon-guitar-v2"), i("steel-guitar")], bass: [i("upright-pizz"), i("bass-finger")], lead: [i("concert-flute"), i("sax-tenor")],
              kit: "kit-hand-percussion", genre: .jazz)),
        (["salsa", "сальс*", "latin*", "латин*", "cumbia", "кумби*", "mambo", "мамбо", "cuban", "кубин*"],
         Band("latin", chords: [i("grand-steinway"), i("piano-v2")], bass: [i("upright-pizz"), i("bass-finger")], lead: [i("brass-section"), i("trumpet")],
              kit: "kit-hand-percussion", genre: .afro)),
        (["flamenco", "фламенко", "rumba", "румб*", "gypsy", "gipsy", "цыганск*"],
         Band("flamenco", chords: [i("nylon-guitar-v2")], bass: [i("upright-pizz"), i("contrabass")], lead: [i("violin-solo"), i("nylon-guitar-v2")],
              kit: "kit-cajon", genre: .acoustic)),
        (["tango", "танго"],
         Band("tango", chords: [i("accordion")], bass: [i("contrabass"), i("upright-pizz")], lead: [i("violin-solo")], genre: .acoustic)),
        (["reggae", "регги", "рэгги", "ska", "ска", "dub", "даб", "dancehall", "дэнсхолл"],
         Band("reggae", chords: [i("electric-muted"), i("organ-drawbar")], bass: [i("bass-flatwound"), i("bass-finger")], lead: [i("organ-drawbar")], kit: "kit-studio")),
        (["country", "кантри", "bluegrass", "блюграсс"],
         Band("country", chords: [i("steel-guitar")], bass: [i("upright-pizz"), i("bass-finger")], lead: [i("banjo"), i("harmonica")], kit: "kit-studio", genre: .acoustic)),
        (["celtic", "кельт*", "irish", "ирландск*", "scottish", "шотландск*"],
         Band("celtic", chords: [i("folk-harp"), i("nylon-guitar-v2")], bass: [i("upright-pizz")], lead: [i("recorder"), i("violin-solo")], kit: "kit-hand-percussion", genre: .world)),
        (["folk*", "фолк*", "singer songwriter", "бард", "барды", "бардовск*", "americana"],
         Band("folk", chords: [i("steel-guitar"), i("nylon-guitar-v2")], bass: [i("upright-pizz")], lead: [i("violin-solo"), i("harmonica")], kit: "kit-cajon", genre: .acoustic)),
        (["blues*", "блюз*"],
         Band("blues", chords: [i("electric-clean"), i("organ-drawbar")], bass: [i("bass-finger"), i("upright-pizz")], lead: [i("harmonica")], kit: "kit-studio", genre: .rock)),
        (["gospel", "госпел*"],
         Band("gospel", chords: [i("organ-drawbar")], bass: [i("bass-flatwound"), i("bass-finger")], lead: [i("grand-steinway")], kit: "kit-studio", genre: .rnb)),
        (["rapcore", "рэпкор*", "rap rock", "рэп рок", "nu metal", "ню метал*", "punk*", "панк*", "metal", "heavy metal", "metalcore", "метал", "металл", "grunge", "гранж*", "hard rock", "хард рок",
          // 73 · Andrey: "in the spirit of Kasabian, Limp Bizkit, Linkin Park and Static-X" is a distorted-guitar band.
          "alternative rock", "alt rock", "альтернатив* рок*", "post grunge", "industrial rock", "индастриал*", "тяжел* рок*",
          "kasabian", "касабиан*", "limp bizkit", "лимп бизкит*", "linkin park", "линкин парк*", "static x", "статик икс*",
          "korn", "слипкнот*", "slipknot", "system of a down", "rage against the machine", "deftones", "evanescence",
          // 74 · the classic hard-rock and metal names a musician types as a reference (Scorpions, AC/DC, Metallica, Nirvana…).
          "scorpions", "скорпионс*", "скорпионз*", "ac dc", "acdc", "metallica", "металлик*", "nirvana", "нирван*", "guns n roses", "guns and roses",
          "ганс н роузес", "deep purple", "дип перпл", "led zeppelin", "лед зеппелин*", "black sabbath", "iron maiden", "айрон мэйден*",
          "motorhead", "pantera", "megadeth", "rammstein", "рамштайн*", "foo fighters", "green day", "the offspring", "metal ballad", "рок баллад*"],
         Band("punk", chords: [i("electric-overdrive")], bass: [i("bass-vintage"), i("bass-finger")], kit: "kit-rock", genre: .rock)),
        (["indie", "инди"],
         Band("indie", chords: [i("electric-clean")], bass: [i("bass-finger")], lead: [i("glockenspiel")], kit: "kit-studio", genre: .pop)),
        (["ballad*", "баллад*"],
         Band("ballad", chords: [i("grand-steinway"), i("piano-v2")], bass: [i("bass-finger"), i("upright-pizz")], lead: [i("strings-ensemble"), i("violins")], kit: "kit-brushes")),
        (["ambient", "эмбиент*", "амбиент*", "meditat*", "медитац*", "new age", "drone"],
         Band("ambient", chords: [i("strings-ensemble"), pad], bass: [i("upright-pizz"), i("upright-arco")], lead: [i("hand-chimes"), i("vibes")])),
        // 67: Andrey's "space chillout with a light beat": a soft electric band, not the lo-fi trio.
        (["chillout", "chill out", "чиллаут*", "чилаут*", "downtempo", "даунтемп*", "lounge", "лаунж*", "космическ*", "space"],
         Band("chillout", chords: [i("rhodes"), pad], bass: [i("bass-finger"), synthBass], lead: [i("vibes"), softLead], genre: .lofi)),
        (["cinematic", "кинематограф*", "film score", "soundtrack*", "саундтрек*", "epic", "эпическ*", "orchestral", "оркестров*", "trailer"],
         Band("cinematic", chords: [i("strings-ensemble")], bass: [i("cellos"), i("contrabass")], lead: [i("french-horn"), i("trumpet")], kit: "kit-orchestral", genre: .rock, yields: true)),
        (["classical", "классическ* музык*", "chamber", "камерн*", "baroque", "барокко", "string quartet", "квартет*"],
         Band("classical", chords: [i("strings-ensemble"), i("violins")], bass: [i("cello-solo"), i("cellos")], lead: [i("violin-solo")], beat: false)),
        (["edm", "эдм", "электронн*", "электроник*"],
         Band("edm", chords: [pad], bass: [synthBass], lead: [pluck], genre: .house)),
    ]

    /// Every genre's band (a switch, so a new genre must choose): bands play recorded
    /// instruments, electronic styles their synths; kits stay the genre's (`RecordedKits`).
    static func band(for genre: BeatPreset.Genre) -> Band {
        let id = genre.rawValue
        switch genre {
        case .trap: return Band(id, chords: [pad], bass: [synthBass], lead: [i("glockenspiel")])
        case .drill: return Band(id, chords: [i("strings-spiccato"), pad], bass: [synthBass])
        case .phonk: return Band(id, chords: [pluck], bass: [synthBass])
        case .boomBap: return Band(id, chords: [i("rhodes"), i("piano-v2"), i("electric-muted")], bass: [i("upright-pizz"), i("bass-finger")])
        case .westCoast: return Band(id, chords: [i("rhodes")], bass: [synthBass], lead: [softLead])
        case .lofi: return Band(id, chords: [i("rhodes"), i("electric-clean"), i("upright-piano")], bass: [i("upright-pizz"), i("bass-flatwound"), i("bass-finger")],
                              lead: [i("vibes"), i("electric-clean"), i("kalimba")])
        case .rnb: return Band(id, chords: [i("rhodes"), i("electric-clean"), i("piano-v2")], bass: [i("bass-flatwound"), i("bass-finger")])
        case .pop: return Band(id, chords: [i("piano-v2"), i("steel-guitar"), i("electric-clean")], bass: [i("bass-finger"), synthBass])
        case .house: return Band(id, chords: [i("grand-steinway"), i("piano-v2")], bass: [synthBass])
        case .techno: return Band(id, chords: [pad], bass: [synthBass], lead: [pluck])
        case .garage: return Band(id, chords: [i("organ-drawbar")], bass: [synthBass])
        case .dnb, .bass: return Band(id, chords: [pad], bass: [synthBass])
        case .reggaeton, .jersey, .electro: return Band(id, chords: [pluck], bass: [synthBass])
        case .afro: return Band(id, chords: [i("electric-clean")], bass: [i("bass-finger")], lead: [i("kalimba")])
        case .funk: return Band(id, chords: [i("electric-muted"), i("rhodes"), i("organ-drawbar")], bass: [i("bass-vintage"), i("bass-finger")], lead: [i("brass-section"), i("sax-tenor")])
        case .rock: return Band(id, chords: [i("electric-overdrive")], bass: [i("bass-vintage"), i("bass-finger")], lead: [i("electric-clean"), i("organ-drawbar")])
        case .synthwave: return Band(id, chords: [pad], bass: [synthBass], lead: [softLead])
        case .chiptune: return Band(id, chords: [pluck], bass: [synthBass], lead: [softLead])
        case .jazz: return Band(id, chords: [i("grand-steinway"), i("rhodes"), i("archtop-guitar")], bass: [i("upright-pizz"), i("contrabass")], lead: [i("sax-tenor"), i("trumpet"), i("vibes")])
        case .world: return Band(id, chords: [i("dan-tranh"), i("kalimba")], bass: [i("upright-pizz")], lead: [i("concert-flute")])
        case .acoustic: return Band(id, chords: [i("steel-guitar"), i("nylon-guitar-v2"), i("upright-piano")], bass: [i("upright-pizz"), i("bass-finger")])
        }
    }

    // MARK: Reading the words

    /// The band of the style the words name: a style of the table, else the genre they point to;
    /// nil when they name no style.
    public static func band(for text: String) -> Band? {
        style(text) ?? RecordedKits.genre(in: text).map(band(for:))
    }

    /// The style of the table the words name, or nil.
    static func style(_ text: String) -> Band? {
        let words = RulesBackingComposer.genreWords(text)
        guard !words.isEmpty else { return nil }
        // The style named first wins ("Trap: warm indie pop" plays trap, "indie rock" indie); at
        // the same word the table's more specific style wins ("rock ballad", "bossa nova").
        func genre(_ range: Range<Int>) -> Bool {
            !range.isEmpty && RulesBackingComposer.styleGenre(words[range].joined(separator: " ")) != nil
        }
        // The first word a genre name starts at («в стиле босса»: at «босса», not at «в»).
        let genreAt = words.indices.first { index in
            (1...3).contains { length in
                index + length <= words.count && genre(index..<(index + length)) && !genre((index + 1)..<(index + length))
            }
        }
        for index in words.indices where index <= (genreAt ?? words.count) {
            let tail = Array(words[index...])
            guard let band = styles.first(where: { entry in entry.keys.contains { starts(tail, key: $0) } })?.band else { continue }
            return band.yields && RecordedKits.genre(in: text) != nil ? nil : band
        }
        return nil
    }

    /// Whether the key's words start `words`.
    static func starts(_ words: [String], key: String) -> Bool {
        let parts = key.split(separator: " ").map(String.init)
        guard !parts.isEmpty, words.count >= parts.count else { return false }
        return parts.indices.allSatisfy { offset in
            let part = parts[offset], word = words[offset]
            return part.hasSuffix("*") ? word.hasPrefix(part.dropLast()) : word == part
        }
    }

    /// 73 · "Rock anthem with big guitars": the bare word "guitar" reads as the steel-string acoustic, which then beat the
    /// rock band's overdriven guitar. A bare "guitar" follows the style's own guitar (the rock band's overdrive, the
    /// indie band's clean guitar); only a word that says which guitar (acoustic, steel, nylon, classical, folk,
    /// flamenco…) keeps the acoustic. Songs of no style keep the acoustic, as before.
    public static func resolvingBareGuitar(_ instruments: BackingPlan.Instruments, words: String) -> BackingPlan.Instruments {
        var result = instruments
        guard result.chords == "steel-guitar", !namesAcousticGuitar(words), let first = band(for: words)?.chords.first,
              case .instrument(let id) = first, InstrumentCatalog.entry(id)?.family == .guitar else { return instruments }
        result.chords = id
        return result
    }

    /// 73 · Whether the words say which guitar they mean, the acoustic one: «акустическая», "steel", "nylon", "classical", "folk"…
    static func namesAcousticGuitar(_ words: String) -> Bool {
        let text = words.lowercased()
        return ["acoustic", "акустич", "steel", "стальн", "nylon", "нейлон", "classical", "классич", "folk", "фолк", "spanish", "испанск",
                "flamenco", "фламенко", "bossa", "босса", "country", "кантри", "unplugged", "campfire", "у костра", "бард"].contains { text.contains($0) }
    }

    /// 65 · The genre the offline composers play for a style the genres do not name (flamenco: the
    /// acoustic beats, folk: acoustic, gospel: R&B); nil otherwise.
    public static func fallbackGenre(for text: String) -> BeatPreset.Genre? { enabled ? style(text)?.genre : nil }

    /// False when the style is played without drums (classical).
    public static func wantsBeat(_ text: String) -> Bool { enabled ? style(text)?.beat ?? true : true }

    /// True when the words name a style of the table that plays with drums ("flamenco guitar",
    /// "reggae guitar"): its beat, though the words name only melodic instruments.
    static func bringsBeat(_ text: String) -> Bool { enabled && style(text)?.beat == true }

    // MARK: Availability

    /// Whether the app plays the instrument from its own recordings (no download) on `role`.
    public static func available(_ id: String, role: TrackRole) -> Bool {
        guard let entry = InstrumentCatalog.entry(id), entry.fits(role), entry.core != nil else { return false }
        return role != .drums || entry.isKit
    }

    /// Whether `sound` can play on `role`: an available instrument, or a synth preset that exists.
    static func playable(_ sound: Sound, role: TrackRole) -> Bool {
        switch sound {
        case .instrument(let id): available(id, role: role)
        case .synth(let name): role != .drums && SynthPatch.presets.contains { $0.name == name }
        }
    }

    // MARK: The lineup

    /// Where a style's lead may go: nowhere (the musician's own parts), a new melody track (a new
    /// form), or the lead track a generator already wrote (the track builder). `elsewhere`: the
    /// caller writes the melody and puts its instrument on (the whole song's guide), so no melody
    /// instrument is chosen here at all.
    public enum LeadPlace: Sendable { case none, newTrack, existingTrack, elsewhere }

    /// What plays a song's tracks after a plan: catalog ids for `ClaudeBacking.applyInstruments` and
    /// built-in synths for the roles the band plays on one.
    public struct Lineup: Equatable, Sendable {
        public var instruments: BackingPlan.Instruments
        public var synths: [TrackRole: String] = [:]
        /// "only piano", «только пианино»: nothing but what the words name plays.
        public var only = false
        /// "no bass", «без баса», or "only …" without a bass: no bass track is added.
        public var refusesBass = false
        /// "no drums" or "only …" without drums: no beat.
        public var refusesDrums = false
        /// The style's band, when the words name one.
        public var band: Band?
    }

    /// The instruments a song's tracks end up with. Per role, in order: what the plan names
    /// (Claude's answer, the offline plan) unless the musician refuses it; what the musician names;
    /// else the style's band, when the words name a style, the track is not locked and the musician
    /// refuses nothing of it. The lead is filled only where `lead` allows and the plan chose no
    /// instruments of its own (an answer that picks a band and leaves the melody "" wants no lead).
    /// A handpan scale keeps its chords instrument; "keep my sounds" and "only …" fill nothing.
    /// 66: with a style profile, a substitute plays the replaced instrument's role whatever the plan
    /// picks ("cello instead of double bass": the cello on the bass, no double bass anywhere), a
    /// sub-family plays its own band (London jazz: grand piano, arco bass, tenor sax), an acoustic
    /// profile plays no synths and the profile's kit comes before the band's.
    public static func lineup(words: String, plan: BackingPlan.Instruments?, project: Project, lead: LeadPlace, profile: MusicStyleProfile? = nil,
                              variation: UInt64 = 0, recent: [GenerationFingerprint] = []) -> Lineup {
        var named = profile.map { $0.instruments(in: words) ?? BackingPlan.Instruments() } ?? InstrumentRequest.plan(words) ?? BackingPlan.Instruments()
        let only = InstrumentRequest.namesOnly(words)
        let refused = InstrumentRequest.refused(words)
        let wantsBass = InstrumentRequest.mentionsBass(words)
        let refusesBass = InstrumentRequest.refusesBass(words) || (only && named.bass == nil && !wantsBass)
        let refusesDrums = InstrumentRequest.refusesRhythm(words) || (only && !InstrumentRequest.wantsRhythm(words))
        let band = enabled ? profile?.subFamily?.band ?? Self.band(for: words) : nil
        named = resolvingBareGuitar(named, words: words)
        var lineup = Lineup(instruments: BackingPlan.Instruments(), only: only, refusesBass: refusesBass, refusesDrums: refusesDrums, band: band)
        func isRefused(_ id: String) -> Bool {
            if profile?.replaces(id) == true { return true }
            guard let entry = InstrumentCatalog.entry(id) else { return false }
            return refused.contains { InstrumentRequest.covers($0, entry) }
        }
        func value(_ text: String?) -> String? {
            let trimmed = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty || trimmed.lowercased() == "none" || isRefused(trimmed) ? nil : trimmed
        }
        // 66: a substitute plays its role, and only that one.
        let roles: [MusicStyleProfile.Role] = [.chords, .bass, .lead, .drums]
        let pinned: [String?] = roles.map { profile?.substitution(for: $0)?.instrument }
        func swapped(_ id: String?, at place: Int) -> String? {
            guard let id, let profile else { return id }
            return profile.substitutions.contains { $0.role != roles[place] && MusicStyleProfile.same($0.instrument, id) } ? nil : id
        }
        // The plan's picks, and what the musician's words name, per role (chords, bass, melody, drums).
        let picks: [String?] = [plan?.chords, plan?.bass, plan?.melody, plan?.drums].map(value).enumerated().map { place, pick in
            pinned[place] ?? swapped(pick, at: place)
        }
        let asked: [String?] = [named.chords, named.bass, named.melody, named.drums]
        let chose = zip(picks, asked).contains { pick, word in pick != nil && pick != word }
        let fills = band != nil && !only && !InstrumentRequest.keepsSounds(words)
        func free(_ role: TrackRole) -> Bool {
            guard let index = InstrumentTargets.track(for: role, in: project) else { return role == .bass || role == .melody }
            return project.tracks[index].locked != true && project.tracks[index].instrumentSample == nil
        }
        func pick(_ sounds: [Sound], role: TrackRole) -> Sound? {
            // 66: an acoustic profile plays recorded instruments only; an electronic one a synth bass first.
            var sounds = sounds
            if profile?.isAcoustic == true {
                let fallback: [Sound] = switch role { case .harmony: [i("grand-steinway"), i("piano-v2")]; case .bass: [i("upright-pizz")]; default: [] }
                sounds = sounds.filter { if case .synth = $0 { false } else { true } } + fallback
            } else if profile?.isElectronic == true, role == .bass, !sounds.isEmpty {
                sounds = [synthBass] + sounds
            }
            let usable = sounds.filter { sound in
                guard playable(sound, role: role) else { return false }
                guard case .instrument(let id) = sound else { return true }
                return !isRefused(id)
            }
            // 67 · Andrey: "the same keys sound in every draft". A new variation plays the style's next
            // sound (variation 0: the first, as before); each role turns at its own pace.
            guard !usable.isEmpty else { return nil }
            let pace: UInt64 = role == .harmony ? 1 : role == .bass ? 2 : 3
            // 74 · The last songs' sounds in this role weigh less (`Variety`), so a third song in a style does not open on the
            // same instrument again; with no recent songs the legacy rotation is kept.
            let slot: Variety.Slot = role == .harmony ? .chords : role == .bass ? .bass : .lead
            let used = Variety.recentValues(slot, in: recent)
            if !used.isEmpty {
                let soundName: (Sound) -> String = { if case .instrument(let id) = $0 { id } else if case .synth(let name) = $0 { name } else { "" } }
                if let chosen = Variety.pick(usable, slot: slot, seed: variation &+ UInt64(usable.count), recent: used, strict: role == .harmony, name: soundName) { return chosen }
            }
            return usable[Int((variation / pace) % UInt64(usable.count))]
        }
        func fill(_ role: TrackRole, _ sounds: [Sound], allowed: Bool, into slot: WritableKeyPath<BackingPlan.Instruments, String?>, at place: Int) {
            if let chosen = picks[place] ?? asked[place] { lineup.instruments[keyPath: slot] = chosen; return }
            guard allowed, free(role), let sound = pick(sounds, role: role) else { return }
            switch sound {
            case .instrument(let id): lineup.instruments[keyPath: slot] = id
            case .synth(let name): lineup.synths[role] = name
            }
        }
        let melodyTrack = InstrumentTargets.track(for: .melody, in: project)
        let leadAllowed = fills && !chose && !InstrumentRequest.asksAccompanimentOnly(words) && {
            switch lead {
            case .none, .elsewhere: false
            case .newTrack: melodyTrack == nil && project.tracks.count < 8
            case .existingTrack: melodyTrack != nil
            }
        }()
        fill(.harmony, band?.chords ?? [], allowed: fills && project.instrumentPitches == nil, into: \.chords, at: 0)
        // "only piano and bass": the bass asked for plays the style's bass, else a finger bass.
        let bassSounds = band?.bass ?? (only && wantsBass ? [i("bass-finger")] : [])
        fill(.bass, bassSounds, allowed: !refusesBass && (fills || (only && wantsBass)), into: \.bass, at: 1)
        if lead != .elsewhere { fill(.melody, band?.lead ?? [], allowed: leadAllowed, into: \.melody, at: 2) }
        if !refusesDrums {
            if let chosen = picks[3] ?? asked[3] { lineup.instruments.drums = chosen }
            else if fills || (profile?.kitID != nil && !only && !InstrumentRequest.keepsSounds(words)), free(.drums), let kit = profile?.kitID ?? band?.kit, available(kit, role: .drums), !isRefused(kit) {
                lineup.instruments.drums = kit
            }
        }
        return lineup
    }

    /// Whether generators bring the style's band: on in the app and in tests, off under UI tests
    /// unless `--sound-defaults=59` (as recorded kits and genre instruments), so older UI tests
    /// see the songs they always saw.
    public static var enabled: Bool { Build59Launch.current.genreInstruments }

    // MARK: Putting it on the tracks

    /// Puts the lineup's built-in synths on the tracks of their roles: the track's recorded sound
    /// gives way to the synth (a track with its own sample, or a locked one, keeps its sound). A
    /// lead synth for a song with no melody track gets a new track with a calm line over the chords
    /// (as an instrument asked for by name does, `ClaudeBacking.applyInstruments`).
    static func applySynths(_ synths: [TrackRole: String], to project: inout Project) {
        for role in [TrackRole.harmony, .bass, .melody] {
            guard let name = synths[role], let patch = SynthPatch.presets.first(where: { $0.name == name })?.patch else { continue }
            var index = InstrumentTargets.track(for: role, in: project)
            var added = false
            if index == nil, role == .melody, project.tracks.count < 8, (try? project.addMelody()) != nil {
                index = project.tracks.count - 1; added = true
            }
            guard let target = index, project.tracks[target].locked != true, project.tracks[target].instrumentSample == nil else { continue }
            project.tracks[target].studioSound = nil
            project.tracks[target].synth = patch
            if added { MelodyWriting.fillSilent(target, in: &project) }
        }
    }

    /// The bass track a backing added, taken out again ("only piano", "no bass"); a bass track the
    /// song had stays.
    static func removeAddedBass(before: Project, in project: inout Project) {
        guard !before.tracks.contains(where: { $0.role == .bass }) else { return }
        project.tracks.removeAll { $0.role == .bass && $0.clips.isEmpty && $0.locked != true }
    }
}

// MARK: - 65 · What a request keeps, refuses or limits

extension InstrumentRequest {
    /// Words that limit the band to the instruments named ("only piano", "just guitar and voice",
    /// «только пианино», "solo piano"); "solo" counts before the instrument, not in "a sax solo".
    static let onlyBefore: Set<String> = ["only", "just", "solo", "только", "лишь", "соло"]
    static let onlyAfter: Set<String> = ["only", "alone", "только"]

    /// True when the words limit the band to the instruments they name: an "only" word up to three
    /// words before the first instrument named, or right after one.
    public static func namesOnly(_ text: String) -> Bool {
        let list = words(text)
        let wanted = readings(list).filter { !$0.negated }
        guard let first = wanted.first else { return false }
        var back = first.index - 1
        while back >= 0, first.index - back <= 3, !isPunctuation(list[back]) {
            if onlyBefore.contains(list[back]) { return true }
            back -= 1
        }
        return wanted.contains { reading in
            let after = reading.index + reading.length
            return after < list.count && onlyAfter.contains(list[after])
        }
    }

    /// The instruments the words leave out ("no piano", «без гитары»).
    static func refused(_ text: String) -> [InstrumentEntry] {
        readings(words(text)).filter(\.negated).map(\.entry)
    }

    /// Whether leaving out `refused` leaves out `entry` too: the same instrument, the same family
    /// (no guitar is no nylon guitar either), and any piano for "no piano" (an organ stays).
    static func covers(_ refused: InstrumentEntry, _ entry: InstrumentEntry) -> Bool {
        if refused.id == entry.id { return true }
        if refused.family == .keys || entry.family == .keys { return isPiano(refused) && isPiano(entry) }
        return refused.family == entry.family
    }

    static func isPiano(_ entry: InstrumentEntry) -> Bool {
        entry.family == .keys && (entry.id.contains("piano") || entry.id.hasPrefix("grand") || entry.id == "honky-tonk")
    }

    /// "no bass", «без баса», "without the bass line": the bass is left out.
    public static func refusesBass(_ text: String) -> Bool {
        let list = words(text)
        return list.indices.contains { index in
            let word = list[index]
            let bass = word == "bass" || word == "bassline" || (word.hasPrefix("бас") && !word.hasPrefix("басн"))
            return bass && negated(list, at: index)
        }
    }

    /// "and bass", «с басом»: a bass named, not left out (the catalog has no bare "bass" word, so a
    /// bass line asked for by name is read here).
    static func mentionsBass(_ text: String) -> Bool {
        let list = words(text)
        return list.indices.contains { index in
            let word = list[index]
            let bass = word == "bass" || word == "bassline" || (word.hasPrefix("бас") && !word.hasPrefix("басн"))
            return bass && !negated(list, at: index)
        }
    }

    /// "no melody", «без мелодии», "no lead", "no solos", «без лид-мелодии», «без баса и мелодии», «мелодии не нужно»:
    /// the style's lead is left out. (74: the hyphen splits a token, "and" carries a bare negation on to the next
    /// melody word, a melody word may also be refused after it, and a solo is a lead.)
    static func refusesLead(_ text: String) -> Bool {
        let list = words(text).flatMap { word -> [String] in
            word.contains("-") && word.count > 1 ? word.split(separator: "-").map(String.init) : [word]
        }
        let stems = ["melod", "мелоди", "lead", "солист", "solo", "соло", "сольн", "riff", "риф", "topline", "топлайн"]
        let moreNegations: Set<String> = ["никакой", "никакого", "никакую", "никаких", "никакие", "нет", "нету"]
        let afterWords: Set<String> = ["не", "not", "no"]
        return list.indices.contains { index in
            let word = list[index]
            let lead = stems.contains { word.hasPrefix($0) } || word == "лид"
            guard lead else { return false }
            if negated(list, at: index) { return true }
            if index > 0, moreNegations.contains(list[index - 1]) { return true }
            // «без баса и мелодии», "no drums and melody": a bare negation carries on to a melody word ("no drums and
            // a lead guitar" still wants the guitar: only "and" right before the word carries it).
            if index > 1, ["and", "и", "или", "or", "nor"].contains(list[index - 1]), !word.hasPrefix("lead"), !word.hasPrefix("лид"),
               !(index + 1 < list.count && names(list, at: index + 1)), negated(list, at: index - 2) { return true }
            // «мелодии не нужно», "the melody is not needed", "melody: no".
            if word.hasPrefix("melod") || word.hasPrefix("мелоди") || word.hasPrefix("solo") || word.hasPrefix("соло") {
                let rest = list.dropFirst(index + 1).prefix(3)
                if rest.contains(where: { afterWords.contains($0) }), !rest.contains(where: { breaks.contains($0) && $0 != "не" }) { return true }
            }
            return false
        }
    }

    /// 74 · "chords only", «только аккорды», "just chords and a beat", "accompaniment only": nothing on top of the chords,
    /// the beat and the quiet bed.
    static func asksChordsOnly(_ text: String) -> Bool {
        let lower = text.lowercased().replacingOccurrences(of: "ё", with: "е")
        let phrases = ["chords only", "only chords", "only the chords", "just chords", "just the chords", "chords and a beat", "chords and beat",
                       "accompaniment only", "only accompaniment", "only the accompaniment", "backing only", "only a backing", "only harmony",
                       "only the harmony", "no melody", "без мелоди",
                       "только аккорд", "одни аккорды", "лишь аккорд", "только гармони", "только подложк", "только аккомпанемент", "только фон"]
        return phrases.contains { lower.contains($0) }
    }

    /// 74 · Accompaniment only: no lead, no melody, no solo, no riff on top (the words refuse one or ask for chords only).
    static func asksAccompanimentOnly(_ text: String) -> Bool { refusesLead(text) || asksChordsOnly(text) }

    /// "keep my sounds", «оставь инструменты», "the same instruments": no track changes its sound
    /// unless the plan or the words name one.
    static func keepsSounds(_ text: String) -> Bool {
        let lower = text.lowercased().replacingOccurrences(of: "ё", with: "е")
        let phrases = ["keep the sound", "keep my sound", "keep the instrument", "keep my instrument", "same instrument", "same sound",
                       "don't change the instrument", "do not change the instrument", "don't change the sound",
                       "оставь звук", "оставь инструмент", "оставь мои звук", "оставь мои инструмент", "те же инструмент", "те же звук",
                       "не меняй инструмент", "не меняй звук", "сохрани звук", "сохрани инструмент"]
        return phrases.contains { lower.contains($0) }
    }
}
