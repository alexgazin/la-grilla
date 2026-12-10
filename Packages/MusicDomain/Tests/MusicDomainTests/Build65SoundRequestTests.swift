import Testing
import Foundation
@testable import MusicDomain

/// 65 · Tester feedback on build 64: asking for a live handpan and bansuri without drums still
/// fell back to default presets or played a busy, smeared backing. Russian «без ударных: живой
/// хэндпан» left out the hang too (the colon is no word, so «без» reached it: warm keys played the
/// chords). The track builder played house stabs over a club bass line on the synth preset, and
/// acoustic songs went to a spacious room. Every generator's offline path, in Russian and English.
struct Build65SoundRequestTests {
    static let beatless = [
        "тихий эмбиент без ударных: живой хэндпан и бансури",
        "акустика без бита, хэндпан и бансури",
        "quiet ambient, no drums, live handpan and bansuri",
    ]
    static let marimba = "подложка в до миноре: саксофон, бит, контрабас, маримба"

    static func chordTicks(_ project: Project) -> [Int] {
        project.tracks[0].clips.flatMap { clip in
            (project.patterns.first { $0.id == clip.patternID }?.chords ?? []).map { clip.start + $0.tick }
        }
    }

    // MARK: Reading the words

    @Test(arguments: Build65SoundRequestTests.beatless)
    func aNegationLeavesOutTheBeatAndNotTheHandpan(_ text: String) {
        #expect(InstrumentRequest.plan(text) == BackingPlan.Instruments(chords: "hang", melody: "concert-flute"))
        #expect(!InstrumentRequest.wantsRhythm(text))
        #expect(RulesBackingComposer.genre(for: text) == .acoustic)
    }

    @Test func aNegationStillCoversWhatItNames() {
        #expect(InstrumentRequest.plan("флейта без хэндпана") == BackingPlan.Instruments(melody: "concert-flute"))
        #expect(InstrumentRequest.plan("no handpan, just a flute") == BackingPlan.Instruments(melody: "concert-flute"))
        // "Or" carries it on; "and" ends it, as before.
        #expect(InstrumentRequest.plan("no drums or bass, a flute")?.bass == nil)
        #expect(!InstrumentRequest.wantsRhythm("no drums or bass, a flute"))
        #expect(InstrumentRequest.plan("no drums and a marimba")?.chords == "concert-marimba")
    }

    @Test func theBackingRequestWithABeatKeepsEveryInstrumentAndItsKey() throws {
        #expect(InstrumentRequest.plan(Self.marimba) == BackingPlan.Instruments(chords: "concert-marimba", bass: "upright-pizz", melody: "sax-alto"))
        #expect(InstrumentRequest.wantsRhythm(Self.marimba))
        // «в до миноре» is C minor (the bare «минор» pattern read it as C major).
        let brief = try TrackBrief().suggesting(Self.marimba)
        #expect(brief.root == 0 && brief.minor && brief.drums == nil && brief.beatlessGenre == nil)
        #expect(try TrackBrief().suggesting("грув в ля миноре").minor)
        #expect(try TrackBrief().suggesting("минорный грув, 90 bpm").minor)
        let plan = WholeSongPrompt.rulesPlan(WholeSongBrief(text: Self.marimba, language: .russian), fixture: false)
        #expect(plan.key.root == "C" && plan.key.mode == "minor", "\(plan.key)")
        #expect(plan.parts.allSatisfy { $0.rhythm != "none" })
        let another = WholeSongPrompt.rulesPlan(WholeSongBrief(text: Self.marimba, language: .russian, variation: 2), fixture: false)
        #expect(another.key.root == "C" && another.key.mode == "minor", "Another one keeps the key asked for")
    }

    // MARK: Track builder (on this iPhone, and Claude's answer)

    @Test(arguments: Build65SoundRequestTests.beatless)
    func theTrackBuilderPlaysTheGenresTextureOverAHeldRecordedBass(_ text: String) throws {
        let brief = try TrackBrief().suggesting(text)
        #expect(brief.drums == false && brief.beatlessGenre == .acoustic)
        if text.hasPrefix("тихий") || text.hasPrefix("quiet") { #expect(brief.tempo == 82, "Quiet and ambient are calm") }
        let input = TrackBriefTask.Input(text: text, language: "en")
        let offline = try TrackBriefTask.result(try #require(TrackBriefTask.offlinePlan(input)), input: input).output
        // Claude's answer always names a groove; with no beat and no groove in the words it still plays the genre's way.
        let answer = TrackBriefPlan(explanation: "Calm handpan", style: "house", tempo: 80, key: "D", minor: true, length: "8", chords: ["Dm", "Bb", "F", "C"],
                                    instruments: .init(chords: "hang", bass: "", melody: "concert-flute", drums: ""))
        let claude = try TrackBriefTask.result(answer, input: input).output
        #expect(claude.beatlessGenre == .acoustic && claude.drums == false)
        for brief in [brief, offline, claude] {
            let project = try PreparedTrackDraft.make(brief: brief, name: "Handpan", factoryDirectory: nil, sourcePrompt: text).project
            #expect(HandpanBansuriRequestTests.playsHandpanAndFlute(project, melody: 3), "\(project.tracks.map(\.studioSound))")
            #expect(project.tracks[2].studioSound == "upright-pizz", "The bass line plays the recorded upright bass, not the synth preset")
            #expect(project.sections.allSatisfy { $0.backing?.texture == .handpan }, "The handpan's ripple")
            #expect(project.sections.first?.backing?.energy == .calm)
            #expect(Self.chordTicks(project).allSatisfy { $0 % barTicks == 0 }, "No offbeat house stabs")
            let bass = Compiler.notes(project).filter { $0.track == 2 }
            #expect(bass.count == brief.bars && bass.allSatisfy { $0.tick % barTicks == 0 }, "One held root a bar")
            #expect(Compiler.notes(project).contains { $0.track == 3 }, "The flute plays")
        }
    }

    @Test func aGrooveTheDescriptionNamesStaysAGroove() throws {
        let house = try TrackBrief().suggesting("house without drums, flute")
        #expect(house.drums == false && house.beatlessGenre == nil, "House stabs, as asked")
        let project = try PreparedTrackDraft.make(brief: house, name: "House", factoryDirectory: nil).project
        #expect(project.sections.allSatisfy { $0.backing == nil } && project.tracks[2].studioSound == nil)
        let beat = try TrackBrief().suggesting("handpan and a beat")
        #expect(beat.drums == nil && beat.beatlessGenre == nil)
        // An older recipe has no genre and plays as it did.
        var older = try JSONSerialization.jsonObject(with: JSONEncoder().encode(try TrackBrief().suggesting(Self.beatless[0]))) as? [String: Any] ?? [:]
        older["beatlessGenre"] = nil
        let decoded = try JSONDecoder().decode(TrackBrief.self, from: JSONSerialization.data(withJSONObject: older))
        #expect(decoded.beatlessGenre == nil && decoded.instruments?.chords == "hang")
    }

    // MARK: Backing composer and Whole Song

    @Test(arguments: Build65SoundRequestTests.beatless)
    func theOfflineComposerPlaysThemWithoutABeat(_ text: String) throws {
        let project = Project.demo()
        let brief = BackingBrief(style: text, form: .free)
        let plan = RulesBackingComposer.plan(brief, project: project)
        #expect(plan.sections.allSatisfy { $0.rhythm == "none" && $0.texture == ChordTexture.handpan.rawValue })
        let result = try ClaudeBacking.candidate(plan, brief: brief, project: project)
        #expect(HandpanBansuriRequestTests.playsHandpanAndFlute(result.project, melody: 3), "\(result.project.tracks.map(\.studioSound))")
    }

    @Test(arguments: Build65SoundRequestTests.beatless)
    func wholeSongPlaysThemInALittleRoomOnTheUprightBass(_ text: String) throws {
        let language: WholeSongLanguage = text.hasPrefix("quiet") ? .english : .russian
        let run = try WholeSongPipeline.run(WholeSongBrief(text: text, language: language), mode: .rules, defaults: SoundDefaults())
        let draft = try #require(run.draft)
        let guide = try #require(draft.guideIndex)
        #expect(HandpanBansuriRequestTests.playsHandpanAndFlute(draft.project, melody: guide), "\(draft.project.tracks.map(\.studioSound))")
        #expect(draft.project.studioMix?.room == .little, "The handpan rings on by itself: no spacious room on top")
        #expect(draft.project.tracks.first { $0.role == .bass }?.studioSound == "upright-pizz")
    }

    @Test func acousticAndWorldSongsStartInALittleRoom() {
        #expect(StudioRoom.preset(for: .acoustic) == .little && StudioRoom.preset(for: .world) == .little)
        #expect(StudioRoom.preset(for: .lofi) == .spacious && StudioRoom.preset(for: .jazz) == .spacious)
    }
}
