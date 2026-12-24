import Foundation
import Testing
@testable import MusicDomain

/// 84 · The words of an independent check of the song generator: every refusal in every wording, how far it goes, "only", an instrument behind
/// another, keys and modes, tempo wordings, own instruments, artists, everyday words, typing slips and the form.
///
/// A request stands beside what it must bring: `w:` an instrument that plays, `n:` one that must not, `d:`/`b:` drums and bass, `t:` a tempo or a
/// range, `k:` a key, `four` a kick on every beat, `only` nothing but the instruments named, `own:` the musician's own, `note:` a word of a note,
/// `bars:` and `parts:` the form. Every request is composed in three variations by the offline composer and as an answer with no instruments of its own.
@Suite struct Build84PlainWordsTests {
    static let piano = "grand-kawai grand-salamander grand-steinway piano-v2 upright-piano upright-yamaha honky-tonk"
    static let electricPiano = "rhodes fm-piano-tx81z clavisynth-tx81z", organ = "organ-church organ-drawbar organ-renaissance"
    static let electric = "archtop-guitar hollowbody-guitar electric-clean-amp electric-clean electric-crunch-open electric-crunch-palm electric-di electric-muted electric-overdrive electric-power-open electric-power-palm"
    static let distorted = "electric-crunch-open electric-crunch-palm electric-overdrive electric-power-open electric-power-palm"
    static let groups: [String: Set<String>] = [
        "piano": piano, "epiano": electricPiano, "organ": organ, "keys": [piano, electricPiano, organ].joined(separator: " "), "accordion": "accordion", "acguitar": "nylon-guitar-v2 steel-guitar",
        "eguitar": electric, "guitar": "nylon-guitar-v2 steel-guitar " + electric, "nylon": "nylon-guitar-v2", "dist": distorted, "dbass": "upright-pizz upright-arco contrabass",
        "strings": "cello-solo cellos strings-ensemble strings-pizz strings-spiccato strings-tremolo violas violin-solo-pizz violin-solo violins", "violin": "violin-solo violins violin-solo-pizz",
        "viola": "violas", "cello": "cello-solo cellos", "trumpet": "trumpet-muted trumpet-staccato trumpet", "trombone": "trombone", "horn": "french-horn", "tuba": "tuba", "brass": "brass-section",
        "sax": "sax-alto sax-baritone sax-tenor saxello", "flute": "concert-flute piccolo", "clarinet": "clarinet", "harp": "concert-harp folk-harp", "banjo": "banjo", "ukulele": "ukulele", "strumstick": "strumstick", "hang": "hang", "glock": "glockenspiel tex-glock-gliss",
        "steelpan": "steel-pan", "tanpura": "tanpura", "psaltery": "psaltery psaltery-bowed", "synth": "SYNTH",
    ].mapValues { Set($0.split(separator: " ").map(String.init)) }

    /// What a finished song does not keep of its expectations; empty when it keeps all.
    static func misses(_ wants: String, _ result: ClaudeBacking.Result) -> [String] {
        let project = result.project, heard = Build84BandTests.heard(project).filter { !$0.mute }
        let pitched = heard.filter { $0.role != .drums }.map { $0.studioSound ?? "SYNTH" }, drums = heard.contains { $0.role == .drums }
        let bass = heard.contains { $0.role == .bass || SongEditParser.isBassName($0.name) } || pitched.contains { groups["dbass"]!.contains($0) || $0.hasPrefix("bass-") }
        let tonic = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"][project.keyRoot] + (project.minor ? "m" : "")
        func plays(_ names: String) -> Bool { names.split(separator: "|").contains { name in pitched.contains { groups[String(name)]?.contains($0) == true } } }
        var missed: [String] = []
        for want in wants.split(separator: " ").map(String.init) {
            let cut = want.split(separator: ":", maxSplits: 1).map(String.init), value = cut.count > 1 ? cut[1] : ""
            let kept: Bool
            switch cut[0] {
            case "w": kept = plays(value)
            case "n", "own": kept = !plays(value)
            case "d": kept = drums == (value == "yes")
            case "b": kept = bass == (value == "yes")
            case "t": let ends = value.split(separator: "-").compactMap { Double($0) }; kept = ends[0]...ends[ends.count - 1] ~= project.bpm.rounded()
            case "k": kept = tonic == value
            case "bars": kept = project.length / barTicks == Int(value)
            case "parts": kept = project.sections.count == Int(value)
            case "note": kept = result.repairs.contains { $0.contains(value) } || result.repairs.isEmpty == (value == "-")
            case "four":
                let kicks = Compiler.notes(project).filter { project.tracks[$0.track].role == .drums && $0.pad == 0 && ($0.tick + 60) % ppq < 120 }
                kept = Double(Set(kicks.map { ($0.tick + 60) / ppq }).count) > Double(project.length / ppq) * 0.4
            default: Issue.record("unknown expectation \(want)"); kept = false
            }
            if !kept { missed.append(want) }
        }
        return missed
    }

    static func check(_ line: String, variations: [Int] = [0, 3, 6], answers: Bool = true) throws {
        let cut = try #require(line.range(of: " || ")), words = String(line[..<cut.lowerBound]).replacingOccurrences(of: "\\n", with: "\n"), wants = String(line[cut.upperBound...])
        for variation in variations {
            for offline in answers && variation == 0 ? [true, false] : [true] {
                let result = try Build84BandTests.song(words, variation, offline: offline)
                let missed = misses(wants, result)
                #expect(missed.isEmpty, "\(words), variation \(variation)\(offline ? "" : ", an answer"): \(missed) in \(result.project.tracks.map { $0.studioSound ?? "-" }), \(Int(result.project.bpm)) BPM, \(result.repairs)")
            }
        }
    }

    // MARK: 1, 4, 5, 6, 7 · Refusals

    @Test(arguments: [
        // One kind of keys refuses that kind.
        "GoGo Penguin, felt piano, no toy keys || w:piano n:synth", "jazz with piano, no electric keys || w:piano d:yes", "джаз с роялем, без ярких клавишных || w:piano d:yes",
        "фортепиано, без игрушечных клавиш || w:piano", "funk, no keys || n:keys d:yes",
        // One reader for every wording.
        "lose the drums, piano and cello || w:piano w:cello d:no", "handpan w/o drums || w:hang d:no", "handpan, leave out the bass || w:hang b:no", "хэндпан, убери бас || w:hang b:no",
        "рояль и скрипка, чтобы не было барабанов || w:piano w:violin d:no", "джаз без использования пианино, труба || w:trumpet n:piano d:yes", "не люблю пианино, джаз с трубой || w:trumpet n:piano d:yes",
        "synth-free trip hop || n:synth d:yes",
        // A refused thing that is no instrument ends there.
        "no vocals rock || w:guitar d:yes", "без вокала джаз || d:yes b:yes", "no copyright piano music || w:piano", "без слов рояль || w:piano", "без вокала барабаны и бас || d:yes b:yes", "no intro piano ballad || w:piano",
        // Lists.
        "without piano, guitar, strings: handpan and flute || w:hang w:flute n:piano n:guitar n:strings", "handpan without drums, bass, synths || w:hang d:no b:no n:synth",
        "no synths, bass, drums or piano: handpan || w:hang d:no b:no n:piano", "без гитары, флейты и скрипки: аккордеон и контрабас || w:accordion w:dbass n:guitar n:flute n:violin",
        "хэндпан, бас и барабаны не нужны || w:hang d:no b:no",
        // The style behind a refusal keeps its drums.
        "no piano, trumpet jazz || w:trumpet n:piano d:yes", "без гитары, фанк с органом || w:organ n:guitar d:yes", "рояль без гитары, рок || w:piano n:guitar d:yes",
        // What stands behind a refused bass or synth is wanted; "no accordion" is no "no chords".
        "no bass piano || w:piano b:no", "без баса рояль || w:piano b:no", "no need for drums, handpan || w:hang d:no", "аккордеон не надо! вальс, скрипка, рояль || w:violin w:piano n:accordion", "no-guitar jazz || n:guitar d:yes",
        // As before.
        "piano (no drums), cello || w:piano w:cello d:no", "neither drums nor bass, handpan || w:hang d:no b:no", "ни барабанов, ни баса, хэндпан || w:hang d:no b:no", "not only piano, but also a violin || w:piano w:violin",
    ]) func aRefusalLeavesOutWhatItNames(_ line: String) throws { try Self.check(line) }

    @Test(arguments: [
        "Negative prompt: drums, synths. Handpan and cello || w:hang w:cello d:no n:synth", "Exclude: drums. Piano and violin || w:piano w:violin d:no", "Avoid: piano. Jazz with trumpet || w:trumpet n:piano d:yes",
        "Без: барабаны, бас. Хэндпан и виолончель || w:hang w:cello d:no b:no", "Исключить: пианино. Джаз с трубой || w:trumpet n:piano d:yes", "Избегать: ярких клавиш, синтов. Лондонский джаз || w:piano d:yes n:synth",
        "Пианино — нет, труба — да, джаз || w:trumpet n:piano d:yes", "Piano: none. Jazz with trumpet || w:trumpet n:piano d:yes", "Negative: piano, drums. Positive: guitar, cello || w:guitar w:cello n:piano d:no",
        "Style: lofi\\nDrums: no\\nPiano: yes || w:piano d:no", "Стиль: эмбиент\\nИнструменты: хэндпан, виолончель\\nБарабаны: нет || w:hang w:cello d:no", "Negative prompt: no drums, no synths. Handpan and cello || w:hang w:cello d:no n:synth",
    ]) func aLabelRefusesWhatStandsBehindIt(_ line: String) throws { try Self.check(line) }

    /// The composer's two fields are two phrases: a refusal at the end of the first does not run on into the second.
    @Test(arguments: [("rock, no synths", "electric guitar, organ", "w:eguitar w:organ d:yes"), ("фанк без вокала", "орган", "w:organ d:yes"), ("house, no vocals", "piano", "w:piano d:yes")])
    func twoFieldsAreTwoPhrases(_ style: String, _ mood: String, _ wants: String) throws {
        let base = try Build84BandTests.blank()
        var brief = BackingBrief(style: style, mood: mood, keepKeyAndTempo: false, form: .free)
        brief.installedPacks = Build84BandTests.packs
        let result = try ClaudeBacking.candidate(RulesBackingComposer.plan(brief, project: base), brief: brief, project: base)
        #expect(Self.misses(wants, result).isEmpty, "\(result.project.tracks.map { $0.studioSound ?? "-" })")
    }

    /// Words without a refusal stay letter for letter, and reading twice changes nothing.
    @Test func plainWordsAreUntouched() {
        for words in ["handpan and bansuri, D minor, 80 bpm", "джаз с саксофоном", "Am F C G, reggae", "лоу-фай для учёбы", "rock 'n' roll"] { #expect(PlainRequest.text(words) == words) }
        // `RefusedWords` reads this one as it stands.
        #expect(PlainRequest.text("lose the piano, rock") == "lose the piano, rock")
        for words in ["Без: барабаны, бас. Хэндпан", "nothing but piano", "cello/piano, w/o drums"] {
            let once = PlainRequest.text(words)
            #expect(once != words && PlainRequest.text(once) == once, "\(words): \(once)")
        }
    }

    // MARK: 2, 14, 15, 24, 28 · Names

    @Test(arguments: [
        "сопрано-саксофон, контрабас || w:sax w:dbass", "soprano-sax and piano || w:sax w:piano", "альт-саксофон, контрабас || w:sax w:dbass", "баритон-саксофон, джаз || w:sax d:yes", "сопрано-сакс и рояль || w:sax w:piano",
        "funk with keys and guitar || w:keys w:guitar d:yes", "метал с клавишами || w:keys w:guitar d:yes", "джаз с клавишными || w:keys d:yes", "ударка и бас, фанк || d:yes b:yes", "фанк без ударки || d:no b:yes",
        "альт и рояль || w:viola w:piano", "альтернативный рок || w:guitar n:viola d:yes", "альт метал || w:guitar n:viola d:yes", "богатая гармония, рояль || w:piano n:accordion", "туба, джаз || w:tuba d:yes", "гармонь, фолк || w:accordion", "фанк, духовая секция || w:brass d:yes",
        "орган хаммонд, соул || w:organ d:yes", "скрипичный концерт || w:violin", "танпура и флейта || w:tanpura w:flute", "псалтерий, эмбиент || w:psaltery",
        "violn and piano || w:violin w:piano note:violn", "flut and celo || w:flute w:cello", "accordian, folk || w:accordion", "скрыпка и рояль || w:violin w:piano", "вилончель || w:cello", "скрипочка, фоно || w:violin w:piano",
        "cello/piano || w:cello w:piano", "piano/strings/no drums || w:piano w:strings d:no",
    ]) func anInstrumentIsReadHoweverItIsWritten(_ line: String) throws { try Self.check(line) }

    /// A word that looks like an instrument with a letter wrong and is a word of its own stays one.
    @Test(arguments: ["spring rain, calm", "скрепка", "hello, sunny pop", "violet evening", "трубка мира"]) func everydayWordsAreNoTypingSlips(_ words: String) {
        #expect(PlainRequest.respelled(words).isEmpty)
    }

    // MARK: 8, 12 · Whose instrument it is

    @Test(arguments: [
        "strings as a background for the piano || w:strings w:piano", "мягкие струнные как фон для пианино || w:strings w:piano", "ужин под саксофон || w:sax", "вечер под гитару || w:guitar",
        "можно мелодию сыграть на флейте, мягко || w:flute", "я хэндпанист, спокойная подложка || own:hang", "I'm a sax player, jazz backing || own:sax d:yes", "minus one for trumpet, jazz || own:trumpet d:yes",
        "у меня есть скрипка, хочу подыграть || own:violin", "мой инструмент — хэндпан, нужна подложка || own:hang", "play along for clarinet || own:clarinet", "bass player here, funk || b:no d:yes",
    ]) func theMusiciansOwnInstrumentIsLeftOut(_ line: String) throws { try Self.check(line) }

    // MARK: 9 · "Only"

    @Test(arguments: [
        "джаз с соло на саксофоне || w:sax d:yes b:yes", "strings only in the chorus, piano pop || w:piano w:strings d:yes", "рок, орган только в припеве || w:organ w:guitar d:yes", "just like Coldplay, with piano || w:piano d:yes",
        "nothing except piano || w:piano d:no b:no", "без ничего кроме пианино || w:piano d:no b:no", "ничего, кроме струнных || w:strings d:no", "only handpan || w:hang d:no b:no",
        "без баса и соло пианино || w:piano b:no", "handpan solo, D minor, 80 BPM || w:hang d:no b:no k:Dm t:80", "гитара, 80 BPM, ми минор, больше ничего || w:guitar d:no b:no n:keys k:Em t:80", "guitar, 80 BPM, nothing else || w:guitar d:no b:no n:keys",
        "only synths, techno || w:synth d:yes n:keys n:guitar", "только синтезаторы, техно || w:synth d:yes n:keys n:guitar", "sax and nothing but sax || w:sax n:keys n:guitar d:no", "соло на виолончели || w:cello n:keys n:guitar d:no",
    ]) func onlyLimitsTheSongAndNotOnePart(_ line: String) throws { try Self.check(line) }

    // MARK: 10, 11 · Keys and tempo

    @Test(arguments: [
        "D Kurd handpan backing || k:Dm", "Dm lofi 80bpm || k:Dm t:80", "Am, 70 bpm, lofi || k:Am t:70", "C#m, piano || k:C#m", "Cm house 124 || k:Cm t:124", "a-moll, piano || k:Am", "A-dur, гитара || k:A",
        "E dorian funk 104 bpm || k:Em t:104 note:dorian", "ми дорийский, фанк, 104 || k:Em t:104 note:дорийский", "A phrygian metal || k:Am note:phrygian", "am I alone, piano || w:piano",
        "rock at 100 || t:100 d:yes", "рок в темпе 90 || t:90", "рок, темп около 90 || t:90", "rock, 100 beats per minute || t:100", "свинг 160 || t:160", "adagio strings || t:44-76", "house with slow strings || t:118-128 w:strings d:yes",
        "techno with a slow build || t:124-138 d:yes", "piano for 90 seconds of rain, 70 bpm || t:70",
        "very slow piano || t:44-66", "bpm 90.5 rock || t:90-91 d:yes", "stoner rock || t:80-112 d:yes",
    ]) func theKeyAndTheTempoAreTheOnesWritten(_ line: String) throws { try Self.check(line) }

    // MARK: 13, 16, 17, 25, 26, 27 · Styles

    @Test(arguments: [
        "electric guitar without distortion || w:eguitar n:dist", "электрогитара без перегруза, фанк || w:eguitar n:dist d:yes", "organ instead of strings, soul || w:organ n:strings d:yes", "орган вместо струнных, соул || w:organ n:strings d:yes",
        "trumpet, but no other brass, jazz || w:trumpet n:trombone n:horn d:yes", "nothing electronic, handpan || w:hang n:synth", "ничего электронного, хэндпан || w:hang n:synth",
        "Daft Punk || d:yes t:100-130", "в стиле группы Кино || d:yes b:yes w:guitar", "Beach House || d:yes", "Bob Marley || w:guitar d:yes t:60-95", "Miles Davis || w:trumpet|piano|sax d:yes",
        "перегрузка на работе, грустное пианино || w:piano n:dist", "видео о технологиях, рояль || w:piano d:no", "a journey of discovery, piano || w:piano", "роковая женщина, саксофон || w:sax n:dist",
    ]) func theStyleIsTheOneMeant(_ line: String) throws { try Self.check(line) }

    /// The instrument and the beat that make a style play in every variation.
    @Test(arguments: [
        "disco || d:yes b:yes four", "indie rock || w:guitar d:yes b:yes", "folk rock || w:guitar d:yes b:yes", "alternative rock || w:guitar d:yes", "blues rock || w:eguitar d:yes", "country || w:guitar|banjo d:yes", "bluegrass || w:banjo|guitar",
        // Two styles joined, artists known for an instrument, words that name no metal.
        "latin house || d:yes four", "lofi house || d:yes four t:116-128", "symphonic metal || w:dist w:strings d:yes", "klezmer || w:clarinet|violin d:yes n:epiano", "bachata || w:guitar d:yes", "шансон || w:guitar", "авторская песня || w:guitar", "диксиленд без пианино || d:yes n:piano", "dixieland || d:yes", "surf rock || w:eguitar d:yes", "rock ballad || w:guitar|piano d:yes", "рок-баллада || w:guitar|piano d:yes", "indie folk || w:guitar|strumstick|piano|ukulele", "metal, organ || w:organ w:guitar d:yes",
        "BB King || w:eguitar d:yes", "Stan Getz || w:sax d:yes", "Ludovico Einaudi || w:piano d:no", "metal bowls and flute, meditation || w:flute n:guitar d:no", "handpan trance meditation || w:hang d:no",
        "tango || w:accordion", "bossa nova || w:guitar d:yes", "reggae || w:guitar d:yes b:yes",
    ]) func aStyleKeepsWhatMakesIt(_ line: String) throws { try Self.check(line, variations: Array(0..<8)) }

    /// A band the app's own composer has never heard of plays, and the plan says that it is not known.
    @Test func anUnknownNameIsSaid() throws {
        let plan = RulesBackingComposer.plan(BackingBrief(style: "in the style of Zorblax Quintet", mood: "", keepKeyAndTempo: false, form: .free), project: try Build84BandTests.blank())
        #expect(plan.explanation.contains("Zorblax"))
        #expect(!RulesBackingComposer.plan(BackingBrief(style: "in the style of Coldplay", mood: "", keepKeyAndTempo: false, form: .free), project: try Build84BandTests.blank()).explanation.contains("Coldplay"))
    }

    // MARK: 22 · The form

    @Test(arguments: [
        "16 bars, piano || w:piano bars:16", "на 16 тактов, рояль || w:piano bars:16", "32 bars of house || bars:32 d:yes", "piano, 8-bar loop || bars:8", "three parts, piano || parts:3", "из трёх частей, рояль || parts:3",
        "two sections: calm and loud, strings || parts:2 w:strings", "verse chorus verse chorus bridge chorus, pop || parts:6 d:yes", "rock in seven || note:seven d:yes",
    ]) func theFormIsTheOneWritten(_ line: String) throws { try Self.check(line) }

    @Test(arguments: [("30 seconds jingle, ukulele", 30.0), ("две минуты, рок", 120), ("one minute long, 120 bpm, piano", 60)]) func theLengthIsTheOneWritten(_ words: String, _ seconds: Double) throws {
        for variation in [0, 3] {
            let song = try Build84BandTests.song(words, variation).project, length = Double(song.length / barTicks) * 240 / song.bpm
            #expect(abs(length - seconds) <= seconds * 0.3, "\(words): \(length) s")
        }
    }

    @Test func thePartsAreTheOnesWritten() throws {
        for variation in 0..<8 {
            let plain = try Build84BandTests.song("rock, no intro", variation).project
            #expect(StyleHarmony.kind(of: plain.sections[0].name) != .intro, "\(plain.sections.map(\.name))")
        }
        let song = try Build84BandTests.song("verse chorus verse chorus bridge chorus, pop").project
        #expect(song.sections.map { StyleHarmony.kind(of: $0.name) } == [.verse, .chorus, .verse, .chorus, .bridge, .chorus])
        let slow = try Build84BandTests.song("one chord every two bars, piano").project
        for section in slow.sections where section.length / barTicks >= 4 { #expect(Set(Arrangement.harmony(slow, section: section).map { $0.tick / (2 * barTicks) }).count == section.length / barTicks / 2) }
        // Words about one part, a solo or a count of something else are no length.
        for words in ["first 4 bars only bass and drums, funk", "a 4 bar intro, then rock", "every two bars a fill", "rock"] { #expect(AskedForm(words).bars == nil, "\(words)") }
    }

    // MARK: 30 · An answer in another key or with other chords

    @Test func anAnswerKeepsTheKeyAndTheChordsWritten() throws {
        let base = try Build84BandTests.blank()
        func answer(_ words: String, lines: [HookPlan]? = nil) throws -> ClaudeBacking.Result {
            var plan = BackingPlan(title: "Plan", tempo: 94, key: .init(root: "D", mode: "minor"), sections: ["Verse", "Chorus"].map { name in
                .init(name: name, bars: 8, chords: ["Dm", "Bb", "F", "C"].map { .init(symbol: $0, beats: 4) }, rhythm: "pop-four", bass: "rootFifth", texture: "pad", energy: "normal")
            }, explanation: "")
            plan.lines = lines
            return try ClaudeBacking.candidate(plan, brief: BackingBrief(style: words, mood: "", keepKeyAndTempo: false, form: .free), project: base)
        }
        let line = HookPlan(track: "lead", bars: 1, notes: "D5:0:1 A4:1:1", parts: ["Verse"])
        let moved = try answer("pop in E minor", lines: [line])
        #expect(moved.project.keyRoot == 4 && moved.project.minor && moved.repairs.contains { $0.contains("another key") })
        #expect(Arrangement.harmony(moved.project, section: moved.project.sections[0]).prefix(4).map(\.chord.symbol) == ["Em", "C", "G", "D"])
        let written = try answer("поп, аккорды: Am F C G")
        #expect(Arrangement.harmony(written.project, section: written.project.sections[0]).prefix(4).map(\.chord.root) == [9, 5, 0, 7] && written.repairs.contains { $0.contains("other chords") })
        let kept = try answer("pop in D minor")
        #expect(kept.project.keyRoot == 2 && !kept.repairs.contains { $0.contains("another key") || $0.contains("other chords") })
    }
}
