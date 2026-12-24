import Foundation
import Testing
@testable import MusicDomain

/// 65 · Tester feedback on build 64: "it only writes drums and keys". A style request made the new
/// song's studio piano play the chords and the classic bass sound play the bass, whatever the style,
/// whenever Claude answered "" for the instruments (as it was told to unless a sound was named) and
/// always offline; no style got a lead. Now the style's band (`StyleBand`) plays the tracks a plan
/// leaves alone: a bass instrument on the bass, a style instrument on the chords, the style's kit
/// and, where the style wants one, a lead line. What the musician says still wins.
struct Build65ArrangementTests {
    /// What a style request should end up playing: chords, bass, lead (nil: no lead) and kit (nil:
    /// whatever the beat brings). A synth is written as "synth:" + the preset's name.
    struct Expected: CustomTestStringConvertible, Sendable {
        var text: String
        var chords: String
        var bass: String
        var lead: String?
        var kit: String?
        var testDescription: String { text }
    }

    static let styles: [Expected] = [
        Expected(text: "bossa nova", chords: "nylon-guitar-v2", bass: "upright-pizz", lead: "concert-flute", kit: "kit-hand-percussion"),
        Expected(text: "сочини трек в стиле босса-нова", chords: "nylon-guitar-v2", bass: "upright-pizz", lead: "concert-flute", kit: "kit-hand-percussion"),
        Expected(text: "rock ballad", chords: "electric-clean", bass: "bass-vintage", lead: "strings-ensemble", kit: "kit-rock"),
        Expected(text: "рок-баллада о дороге", chords: "electric-clean", bass: "bass-vintage", lead: "strings-ensemble", kit: "kit-rock"),
        Expected(text: "funk", chords: "electric-muted", bass: "bass-vintage", lead: "brass-section", kit: nil),
        Expected(text: "lo-fi hip hop", chords: "rhodes", bass: "upright-pizz", lead: "vibes", kit: "kit-lofi"),
        Expected(text: "flamenco", chords: "nylon-guitar-v2", bass: "upright-pizz", lead: "violin-solo", kit: "kit-cajon"),
        Expected(text: "фламенко", chords: "nylon-guitar-v2", bass: "upright-pizz", lead: "violin-solo", kit: "kit-cajon"),
        Expected(text: "jazz trio", chords: "grand-steinway", bass: "upright-pizz", lead: nil, kit: "kit-brushes"),
        Expected(text: "джазовое трио", chords: "grand-steinway", bass: "upright-pizz", lead: nil, kit: "kit-brushes"),
        Expected(text: "synthwave", chords: "synth:Warm pad", bass: "synth:Synth bass", lead: "synth:Soft lead", kit: nil),
        Expected(text: "reggae", chords: "electric-muted", bass: "bass-flatwound", lead: "organ-drawbar", kit: "kit-studio"),
        Expected(text: "регги", chords: "electric-muted", bass: "bass-flatwound", lead: "organ-drawbar", kit: "kit-studio"),
        Expected(text: "folk with acoustic guitar", chords: "steel-guitar", bass: "upright-pizz", lead: "violin-solo", kit: "kit-cajon"),
        Expected(text: "трэп", chords: "synth:Warm pad", bass: "synth:Synth bass", lead: "glockenspiel", kit: nil),
        // 84: an ambient band holds its low notes on cellos; the double bass he kept getting there is a jazz trio's.
        Expected(text: "ambient with handpan and bansuri", chords: "hang", bass: "cellos", lead: "concert-flute", kit: nil),
    ]

    /// A new empty song as the app makes one (harmony and drums, the studio piano on the chords).
    static func blank() -> Project {
        var project = Project(name: "Blank")
        SoundDefaults().apply(to: &project, genre: nil)
        return project
    }

    /// The composer's backing for `text` (a new form): the offline plan, or Claude's answer with
    /// "" for every instrument when `claude`.
    static func compose(_ text: String, claude: Bool = false, instruments: BackingPlan.Instruments? = nil, form: BackingBrief.Form = .free,
                        project: Project = blank()) throws -> ClaudeBacking.Result {
        let brief = BackingBrief(style: "", mood: text, form: form, lockedSections: BackingBrief.lockingWrittenChords(project))
        var plan = RulesBackingComposer.plan(brief, project: project)
        if claude { plan.instruments = BackingPlan.Instruments(chords: "", bass: "", melody: "", drums: "") }
        if let instruments { plan.instruments = instruments }
        return try ClaudeBacking.candidate(plan, brief: brief, project: project)
    }

    /// A track's sound as the table writes it.
    static func sound(_ track: Track) -> String? {
        if let id = track.studioSound { return id }
        if let patch = track.synth, let preset = SynthPatch.presets.first(where: { $0.patch == patch }) { return "synth:" + preset.name }
        return nil
    }

    static func roles(withNotes project: Project) -> Set<TrackRole> {
        Set(Compiler.notes(project).map { project.tracks[$0.track].role })
    }

    static func hasDrumHits(_ project: Project) -> Bool { Compiler.notes(project).contains { $0.pad >= 0 } }

    static func bassIndex(_ project: Project) -> Int? { project.tracks.firstIndex { $0.role == .bass } }

    /// The bass track plays a bass: a catalog bass or the synth bass.
    static func playsABass(_ project: Project) -> Bool {
        guard let index = bassIndex(project) else { return false }
        let track = project.tracks[index]
        if let id = track.studioSound, let entry = InstrumentCatalog.entry(id) { return entry.family == .bass || entry.roles.contains(.bass) }
        return sound(track) == "synth:Synth bass"
    }

    static func check(_ project: Project, _ style: Expected) {
        let notes = Compiler.notes(project)
        #expect(project.tracks[0].role == .harmony && sound(project.tracks[0]) == style.chords, "\(project.tracks.map(sound))")
        #expect(roles(withNotes: project).count >= 3, "Chords, bass and drums at least: \(roles(withNotes: project))")
        let bass = bassIndex(project)
        #expect(bass.map { sound(project.tracks[$0]) } == style.bass, "\(project.tracks.map(sound))")
        #expect(playsABass(project) && notes.contains { $0.track == bass }, "A bass line on a bass instrument")
        // The band's own melodies (65 · R: a texture's quiet bed may sit under the lead).
        let melodies = InstrumentTargets.melodies(project).filter { !Texture.isBed(project.tracks[$0]) }
        if let lead = style.lead {
            #expect(melodies.count == 1 && melodies.first.map { sound(project.tracks[$0]) } == lead, "\(project.tracks.map(sound))")
            #expect(notes.contains { $0.track == melodies.first }, "The lead has a line to play")
        } else {
            #expect(melodies.isEmpty, "\(project.tracks.map(sound))")
        }
        if let kit = style.kit { #expect(project.tracks[1].studioSound == kit, "\(project.tracks.map(sound))") }
        #expect(hasDrumHits(project), "The style plays a beat")
        #expect(project.tracks.count <= 8)
    }

    // MARK: Styles get their bands

    @Test(arguments: Build65ArrangementTests.styles)
    func theOfflineComposerPlaysTheStylesBand(_ style: Expected) throws {
        let result = try Self.compose(style.text)
        Self.check(result.project, style)
        #expect(!result.repairs.contains { $0.hasPrefix("Claude suggested") || $0.hasPrefix("Skipped") }, "\(result.repairs)")
    }

    @Test(arguments: Build65ArrangementTests.styles)
    func claudeAnsweringEmptyInstrumentsGetsTheStylesBand(_ style: Expected) throws {
        Self.check(try Self.compose(style.text, claude: true).project, style)
    }

    @Test func theChordsAreNoLongerThePianoForEveryStyle() throws {
        var families: Set<String> = []
        var pianos = 0
        for style in Self.styles {
            let chords = try Self.compose(style.text, claude: true).project.tracks[0]
            if let id = chords.studioSound, let entry = InstrumentCatalog.entry(id) {
                families.insert(entry.family.rawValue)
                if InstrumentRequest.isPiano(entry) { pianos += 1 }
            } else if chords.synth != nil {
                families.insert("synth")
            }
        }
        #expect(families.count >= 4, "\(families)")
        #expect(pianos <= 2, "Only the jazz trios play a piano")
        // Before 65 the blank song's chords kept the studio piano under every style.
        #expect(Self.blank().tracks[0].studioSound == "piano-v2")
    }

    // MARK: Claude's own choices

    @Test func claudesOwnPicksStayAndTheBandFillsTheRest() throws {
        let result = try Self.compose("bossa nova", instruments: BackingPlan.Instruments(chords: "rhodes", bass: "", melody: "", drums: ""))
        let project = result.project
        #expect(project.tracks[0].studioSound == "rhodes", "Claude chose the Rhodes")
        #expect(project.tracks[Self.bassIndex(project) ?? 0].studioSound == "upright-pizz", "The band's bass where Claude said \"\"")
        #expect(project.tracks[1].studioSound == "kit-hand-percussion")
        #expect(InstrumentTargets.melodies(project).isEmpty, "An answer that picks a band and leaves the melody \"\" wants no lead")
        // Claude's lead is kept, on the new melody track.
        let lead = try Self.compose("funk", instruments: BackingPlan.Instruments(chords: "", bass: "", melody: "sax-alto", drums: "")).project
        #expect(InstrumentTargets.melodies(lead).map { lead.tracks[$0].studioSound } == ["sax-alto"])
        #expect(lead.tracks[0].studioSound == "electric-muted")
    }

    @Test func theNamedInstrumentBeatsTheBand() throws {
        let piano = try Self.compose("bossa nova with piano", claude: true).project
        #expect(piano.tracks[0].studioSound == "piano-v2" && piano.tracks[Self.bassIndex(piano) ?? 0].studioSound == "upright-pizz")
        let flute = try Self.compose("funk with a flute").project
        #expect(InstrumentTargets.melodies(flute).map { flute.tracks[$0].studioSound } == ["concert-flute"], "\(flute.tracks.map(Self.sound))")
        #expect(flute.tracks[0].studioSound == "electric-muted")
    }

    // MARK: What the musician refuses or keeps

    @Test(arguments: ["bossa nova, no drums", "босса-нова без ударных"])
    func noDrumsLeavesTheBeatOutButKeepsTheBand(_ text: String) throws {
        let project = try Self.compose(text, claude: true).project
        #expect(!Self.hasDrumHits(project))
        #expect(project.tracks[0].studioSound == "nylon-guitar-v2" && Self.playsABass(project))
        #expect(Self.roles(withNotes: project).isSuperset(of: [.harmony, .bass, .melody]))
    }

    @Test(arguments: ["only piano", "solo piano ballad", "только пианино"])
    func onlyPianoPlaysThePianoAlone(_ text: String) throws {
        #expect(InstrumentRequest.namesOnly(text) && !InstrumentRequest.wantsRhythm(text))
        for claude in [false, true] {
            let project = try Self.compose(text, claude: claude).project
            #expect(project.tracks[0].studioSound == "piano-v2")
            #expect(Self.bassIndex(project) == nil, "No bass track: \(project.tracks.map(\.role))")
            #expect(InstrumentTargets.melodies(project).isEmpty && !Self.hasDrumHits(project))
            #expect(Self.roles(withNotes: project) == [.harmony])
        }
        // A piano and a bass asked for: the bass plays.
        let duo = try Self.compose("only piano and bass").project
        #expect(Self.playsABass(duo) && !Self.hasDrumHits(duo))
    }

    @Test(arguments: ["rock ballad without bass", "рок-баллада без баса"])
    func noBassLeavesTheBassOut(_ text: String) throws {
        #expect(InstrumentRequest.refusesBass(text))
        let project = try Self.compose(text, claude: true).project
        #expect(Self.bassIndex(project) == nil && project.sections.allSatisfy { $0.backing?.bass == nil })
        #expect(project.tracks[0].studioSound == "electric-clean" && Self.hasDrumHits(project))
    }

    @Test func noLeadAndNoGuitarAreHeard() throws {
        let calm = try Self.compose("bossa nova without melody").project
        #expect(InstrumentTargets.melodies(calm).isEmpty)
        let noGuitar = try Self.compose("flamenco, no guitar").project
        #expect(noGuitar.tracks[0].studioSound == "piano-v2", "No guitar: the chords keep their piano")
        #expect(InstrumentTargets.melodies(noGuitar).map { noGuitar.tracks[$0].studioSound } == ["violin-solo"])
    }

    @Test(arguments: ["bossa nova, keep my instruments", "босса-нова, оставь инструменты"])
    func keepMySoundsChangesNoSound(_ text: String) throws {
        let project = try Self.compose(text, claude: true).project
        #expect(project.tracks[0].studioSound == "piano-v2")
        #expect(project.tracks[Self.bassIndex(project) ?? 0].studioSound == nil && InstrumentTargets.melodies(project).isEmpty)
    }

    @Test func lockedTracksAndOwnSamplesKeepTheirSound() throws {
        var song = Self.blank()
        song.tracks[0].locked = true
        song.tracks[1].locked = true
        let project = try Self.compose("rock ballad", claude: true, project: song).project
        #expect(project.tracks[0].studioSound == "piano-v2" && project.tracks[1].studioSound == song.tracks[1].studioSound)
        #expect(project.tracks[Self.bassIndex(project) ?? 0].studioSound == "bass-vintage", "The unlocked bass plays the band's")
    }

    @Test func aHandpanScaleKeepsItsChordsInstrument() throws {
        var song = Self.blank()
        try ScaleEditing.setScale(ScaleCatalog.kind("kurd"), root: 2, in: &song)
        try song.setInstrument("hang", track: 0)
        let project = try Self.compose("bossa nova", claude: true, project: song).project
        #expect(project.tracks[0].studioSound == "hang")
        #expect(Self.playsABass(project) && project.tracks[1].studioSound == "kit-hand-percussion")
    }

    @Test func aKeptFormGetsTheBandButNoNewLead() throws {
        let song = Project.demo()
        let project = try Self.compose("reggae", claude: true, form: .keep, project: song).project
        #expect(project.tracks[0].studioSound == "electric-muted" && Self.playsABass(project))
        #expect(InstrumentTargets.melodies(project) == InstrumentTargets.melodies(song), "The musician's parts stay theirs")
    }

    // MARK: Other generators

    @Test(arguments: ["flamenco", "рок-баллада"])
    func wholeSongByRulesPlaysTheBandUnderOneGuide(_ text: String) throws {
        let language: WholeSongLanguage = text.first.map { $0.isASCII } == true ? .english : .russian
        let run = try WholeSongPipeline.run(WholeSongBrief(text: text, language: language), mode: .rules, defaults: SoundDefaults())
        let draft = try #require(run.draft)
        let project = draft.project
        #expect(project.tracks[0].studioSound == (text == "flamenco" ? "nylon-guitar-v2" : "electric-clean"), "\(project.tracks.map(Self.sound))")
        #expect(Self.playsABass(project))
        #expect(InstrumentTargets.melodies(project).filter { !Texture.isBed(project.tracks[$0]) } == [draft.guideIndex].compactMap { $0 },
                "The guide is the only melody (under it, at most the texture's bed: 65 · R)")
    }

    @Test func wholeSongSynthChordsKeepTheirSynth() throws {
        let run = try WholeSongPipeline.run(WholeSongBrief(text: "synthwave", language: .english), mode: .rules, defaults: SoundDefaults())
        let project = try #require(run.draft).project
        #expect(Self.sound(project.tracks[0]) == "synth:Warm pad", "\(project.tracks.map(Self.sound))")
    }

    @Test func theTrackBuilderPlaysTheBandOnItsTracks() throws {
        let text = "lo-fi hip hop"
        let input = TrackBriefTask.Input(text: text, language: "en")
        let brief = try TrackBriefTask.result(try #require(TrackBriefTask.offlinePlan(input)), input: input).output
        let project = try PreparedTrackDraft.arrangedProject(brief: brief, name: "T", sourcePrompt: text)
        #expect(project.tracks[0].studioSound == "rhodes")
        let bass = try #require(InstrumentTargets.track(for: .bass, in: project))
        #expect(project.tracks[bass].studioSound == "upright-pizz")
        #expect(project.tracks.count == (try PreparedTrackDraft.arrangedProject(brief: brief, name: "T")).tracks.count, "No track is added")
    }

    // MARK: Reading styles

    @Test func stylesAndBeats() {
        #expect(StyleBand.band(for: "epic trap")?.id == "trap", "A loose word gives way to the genre")
        #expect(StyleBand.band(for: "cinematic")?.id == "cinematic")
        #expect(StyleBand.band(for: "Trap warm indie pop about the sea")?.id == "trap", "The style named first wins: a genre chip")
        #expect(StyleBand.band(for: "indie rock")?.id == "alt-rock" /* 84: a rock band with its guitar, the indie one starts on a Rhodes */ && StyleBand.band(for: "folk ballad")?.id == "folk")
        #expect(StyleBand.band(for: "lo-fi with a swing feel")?.id == "lofi", "A swing feel is no big band")
        #expect(StyleBand.band(for: "metallic hats") == nil)
        #expect(StyleBand.band(for: "a song about the sea") == nil)
        #expect(StyleBand.fallbackGenre(for: "flamenco") == .acoustic && StyleBand.fallbackGenre(for: "funk") == nil)
        #expect(InstrumentRequest.wantsRhythm("flamenco guitar") && InstrumentRequest.wantsRhythm("reggae guitar"))
        #expect(!InstrumentRequest.wantsRhythm("classical piano") && !InstrumentRequest.wantsRhythm("handpan and bansuri flute"))
        #expect(InstrumentRequest.wantsRhythm("only piano and drums"))
        let classical = RulesBackingComposer.plan(BackingBrief(style: "classical", form: .free), project: Self.blank())
        #expect(classical.sections.allSatisfy { $0.rhythm == "none" }, "Classical plays without drums")
        let flamenco = RulesBackingComposer.plan(BackingBrief(style: "flamenco", form: .free), project: Self.blank())
        #expect(flamenco.sections.contains { BeatPreset.preset($0.rhythm)?.genre == .acoustic })
    }

    /// Every instrument of the table plays from the app's own recordings on its role, and every
    /// synth is a preset: no band waits for a download.
    @Test func everyBandPlaysWithoutADownload() {
        let bands = StyleBand.styles.map(\.band) + BeatPreset.Genre.allCases.map(StyleBand.band(for:))
        for band in bands {
            for (sounds, role) in [(band.chords, TrackRole.harmony), (band.bass, .bass), (band.lead, .melody)] {
                for sound in sounds { #expect(StyleBand.playable(sound, role: role), "\(band.id): \(sound)") }
            }
            if let kit = band.kit { #expect(StyleBand.available(kit, role: .drums), "\(band.id): \(kit)") }
            #expect(!band.chords.isEmpty && !band.bass.isEmpty, "\(band.id) has chords and a bass")
        }
    }
}
