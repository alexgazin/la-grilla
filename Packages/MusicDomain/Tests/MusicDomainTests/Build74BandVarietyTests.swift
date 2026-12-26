import Testing
@testable import MusicDomain

/// 74 · "The generator keeps returning to the same techniques and timbres": the style bands list real
/// choices, the heavy styles are told apart, and styles musicians ask for have a band.
@Suite struct Build74BandVarietyTests {
    static var allBands: [StyleBand.Band] { StyleBand.styles.map(\.band) + BeatPreset.Genre.allCases.map(StyleBand.band(for:)) }

    static func ids(_ sounds: [StyleBand.Sound]) -> [String] {
        sounds.compactMap { if case .instrument(let id) = $0 { id } else { nil } }
    }

    /// Bands that are one instrument by nature, with the reason.
    static let oneChordInstrument: [String: String] = ["flamenco": "a flamenco band is the guitar (two guitars at most)"]
    /// Bands whose bass is the built-in synth bass by nature (the style has no other bass).
    static let synthBassOnly: Set<String> = ["trap", "drill", "phonk", "techno", "dnb", "bass", "jersey", "electro", "chiptune"]

    @Test func everyInstrumentExistsAndPlaysFromTheApp() {
        for band in Self.allBands {
            for (role, sounds) in [(TrackRole.harmony, band.chords), (.bass, band.bass), (.melody, band.lead)] {
                for sound in sounds { #expect(StyleBand.playable(sound, role: role), "\(band.id): \(sound)") }
                for id in Self.ids(sounds) { #expect(InstrumentCatalog.entry(id) != nil, "\(band.id): \(id)") }
            }
            for kit in StyleBand.kitOptions(band) { #expect(StyleBand.available(kit, role: .drums), "\(band.id): \(kit)") }
        }
    }

    @Test func noListRepeatsAndBandIDsAreUnique() {
        for band in Self.allBands {
            for list in [band.chords, band.bass, band.lead] { #expect(list.count == Set(list.map { "\($0)" }).count, "\(band.id) repeats a sound") }
            let kits = StyleBand.kitOptions(band)
            #expect(kits.count == Set(kits).count)
        }
        // A band id may repeat only as the same band (neo soul reads as the R&B band).
        for id in Set(Self.allBands.map(\.id)) {
            #expect(Set(Self.allBands.filter { $0.id == id }.map { "\($0)" }).count == 1, "\(id)")
        }
    }

    @Test func everyBandOffersRealChoices() {
        for band in Self.allBands {
            if let reason = Self.oneChordInstrument[band.id] {
                #expect(band.chords.count >= 2 && !reason.isEmpty, "\(band.id)")
            } else {
                #expect(band.chords.count >= 3, "\(band.id) chords: \(band.chords.count)")
            }
            #expect(band.bass.count >= 2 || Self.synthBassOnly.contains(band.id), "\(band.id) bass: \(band.bass.count)")
            #expect(band.lead.isEmpty || band.lead.count >= 2, "\(band.id) lead: \(band.lead.count)")
        }
        let leads = Self.allBands.filter { !$0.lead.isEmpty }
        #expect(leads.filter { $0.lead.count >= 3 }.count * 2 >= leads.count, "most bands with a lead offer three")
    }

    @Test func fewBandsStartOnAGuitar() {
        let guitars: Set<String> = ["electric-clean", "electric-muted", "electric-overdrive", "nylon-guitar-v2", "steel-guitar", "archtop-guitar", "ukulele", "banjo", "strumstick"]
        let unique = Dictionary(grouping: Self.allBands, by: \.id).compactMap(\.value.first)
        // 84: rock, country, gypsy jazz or a fado without their guitar were not that style, so they keep it in every variation (`signature`);
        // of the styles that may start on anything few start on a guitar.
        let open = unique.filter { $0.signature == 0 }
        let first = open.filter { band in Self.ids(band.chords).first.map(guitars.contains) ?? false }
        #expect(Double(first.count) / Double(open.count) <= 0.30, "\(first.count) of \(open.count): \(first.map(\.id))")
        // Plucked, mallet and key sounds the old tables never picked are in use now.
        let used = Set(unique.flatMap { Self.ids($0.chords + $0.bass + $0.lead) })
        for id in ["ukulele", "banjo", "strumstick", "mbira", "kalimba", "vibes", "glockenspiel", "concert-harp", "organ-drawbar", "rhodes"] where InstrumentCatalog.entry(id) != nil {
            #expect(used.contains(id), "\(id)")
        }
    }

    @Test func heavyStylesAreToldApart() {
        let expected: [(String, String)] = [
            ("Scorpions", "hard-rock"), ("скорпионс", "hard-rock"), ("hard rock", "hard-rock"), ("хард рок", "hard-rock"),
            ("Metallica", "metal"), ("heavy metal", "metal"), ("метал", "metal"), ("Rammstein", "metal"),
            ("Nirvana", "grunge"), ("grunge", "grunge"), ("гранж", "grunge"),
            ("Linkin Park", "nu-metal"), ("Korn", "nu-metal"), ("nu metal", "nu-metal"), ("rap rock", "nu-metal"),
            ("Kasabian", "alt-rock"), ("alternative rock", "alt-rock"), ("britpop", "alt-rock"),
            ("punk", "punk"), ("панк", "punk"), ("ska punk", "ska-punk"), ("metal ballad", "metal-ballad"), ("rock ballad", "rock-ballad"),
        ]
        for (words, id) in expected { #expect(StyleBand.band(for: words)?.id == id, "\(words) -> \(String(describing: StyleBand.band(for: words)?.id))") }
        let rockFirst = ["hard-rock", "metal", "nu-metal", "grunge", "punk", "ska-punk"]
        for id in rockFirst.filter({ $0 != "ska-punk" }) {
            let band = Self.allBands.first { $0.id == id }
            #expect(Self.ids(band?.chords ?? []).first == "electric-overdrive", "\(id)")
            #expect(band?.kit == "kit-rock", "\(id)")
        }
        for id in ["rock-ballad", "metal-ballad"] {
            let band = Self.allBands.first { $0.id == id }
            #expect(Self.ids(band?.chords ?? []).contains { $0 == "electric-clean" || $0 == "nylon-guitar-v2" } && Self.ids(band?.chords ?? []).first != "electric-overdrive", "\(id)")
            #expect(band?.lead.isEmpty == false && band?.kit == "kit-rock", "\(id)")
        }
    }

    @Test func oldKeywordsStillResolve() {
        let phrases = ["рок", "rock", "джаз", "jazz", "босса-нова", "bossa nova", "samba", "самба", "lo-fi", "lofi", "ambient", "эмбиент", "Kasabian", "Scorpions", "метал", "metal",
                       "punk", "панк", "grunge", "гранж", "nu metal", "hard rock", "rock ballad", "рок-баллада", "power ballad", "ballad", "баллада", "jazz trio", "big band",
                       "salsa", "сальса", "latin", "flamenco", "фламенко", "tango", "танго", "reggae", "регги", "ska", "country", "кантри", "bluegrass", "celtic", "кельтская",
                       "folk", "фолк", "бард", "blues", "блюз", "gospel", "госпел", "indie", "инди", "chillout", "чиллаут", "cinematic", "epic", "classical", "baroque",
                       "edm", "trap", "drill", "boom bap", "house", "techno", "synthwave", "funk", "disco", "afrobeat", "pop", "r&b", "dnb", "chiptune"]
        #expect(phrases.count >= 40)
        for phrase in phrases { #expect(StyleBand.band(for: phrase) != nil, "\(phrase)") }
        #expect(StyleBand.band(for: "bossa nova")?.id == "bossa" && StyleBand.band(for: "джаз")?.id == "jazz")
        #expect(StyleBand.band(for: "ska")?.id == "reggae" && StyleBand.band(for: "индие инди")?.id == "indie")
        #expect(StyleBand.band(for: "neo soul")?.id == "rnb")
        #expect(StyleBand.band(for: "metallic hats") == nil && StyleBand.band(for: "a song about the sea") == nil && StyleBand.band(for: "surface tension") == nil)
    }

    @Test func newStylesHaveTheirBands() {
        let expected: [(String, String)] = [
            ("disco", "disco"), ("диско", "disco"), ("nu disco", "disco"),
            ("city pop", "city-pop"), ("сити поп", "city-pop"),
            ("k-pop", "k-pop"), ("kpop", "k-pop"), ("к-поп", "k-pop"),
            ("dream pop", "dream-pop"), ("shoegaze", "dream-pop"), ("шугейз", "dream-pop"),
            ("trip hop", "trip-hop"), ("trip-hop", "trip-hop"), ("трип-хоп", "trip-hop"),
            ("surf rock", "surf"), ("surf", "surf"), ("серф-рок", "surf"),
            ("balkan brass", "balkan"), ("балканская музыка", "balkan"), ("klezmer", "klezmer"), ("gypsy jazz", "gypsy-jazz"),   // 84: guitars and a violin, no accordion and tuba
            
            ("amapiano", "amapiano"), ("амапиано", "amapiano"),
            ("soul", "soul"), ("соул", "soul"), ("motown", "soul"),
            ("ska punk", "ska-punk"), ("ска-панк", "ska-punk"),
            ("funk", "funk"), ("фанк", "funk"), ("afrobeat", "afro"), ("country", "country"), ("blues", "blues"), ("gospel", "gospel"), ("reggae", "reggae"),
        ]
        for (words, id) in expected { #expect(StyleBand.band(for: words)?.id == id, "\(words) -> \(String(describing: StyleBand.band(for: words)?.id))") }
    }

    @Test func newBandsFitTheirStyle() {
        func band(_ id: String) -> StyleBand.Band? { Self.allBands.first { $0.id == id } }
        let banned: [String: Set<String>] = ["techno": ["banjo", "ukulele", "kalimba"], "edm": ["banjo", "ukulele"], "metal": ["banjo", "ukulele", "kalimba"]]
        for (id, no) in banned {
            let used = Set(Self.ids((band(id)?.chords ?? []) + (band(id)?.lead ?? [])))
            #expect(used.isDisjoint(with: no), "\(id)")
        }
        // The aliases lead to a band id the texture table knows.
        for (id, base) in StyleBand.textureAlias { #expect(TextureSpec.preset(style: base) != nil, "\(id) -> \(base)") }
    }

    @Test func kitsAreAdditiveAndPure() {
        for band in Self.allBands {
            let options = StyleBand.kitOptions(band)
            if let kit = band.kit { #expect(options.first == kit, "\(band.id)") }
            #expect(StyleBand.kit(of: band, seed: 0) == options.first)
            #expect(StyleBand.kit(of: band, seed: 7) == StyleBand.kit(of: band, seed: 7))
        }
        #expect(Set((0..<8).compactMap { StyleBand.kit(of: StyleBand.band(for: "rock ballad")!, seed: $0) }).count >= 3)
    }

    @Test func bandBySeedSpreadsAndIsDeterministic() {
        let picks = (0..<200).map { StyleBand.bandBySeed(UInt64($0)).id }
        #expect(Set(picks).count >= 5, "\(Set(picks))")
        #expect(picks == (0..<200).map { StyleBand.bandBySeed(UInt64($0)).id })
        #expect(Set(picks).isSubset(of: Set(StyleBand.safeBandIDs)))
        #expect(StyleBand.safeBandIDs.allSatisfy { id in Self.allBands.contains { $0.id == id } })
        #expect(StyleBand.bandBySeed(UInt64.max).id == StyleBand.bandBySeed(UInt64.max).id)
    }
}
