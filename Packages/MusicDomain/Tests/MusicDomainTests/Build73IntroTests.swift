import Foundation
import Testing
@testable import MusicDomain

/// 73 · "Start with a handpan, then a rock band": the instrument the words open with plays the intro on a track of its
/// own, arpeggiating the intro's chords, while the rest of the band rests in it and plays the other parts.
struct Build73IntroTests {
    @Test(arguments: [
        "Start with a handpan, then a rock band",
        "The song begins with handpan and goes into rock",
        "opens with a soft handpan, heavy guitars after",
        "intro on handpan, then drums and guitars",
        "handpan intro, then a big rock chorus",
        "Начни с хэндпана, потом рок-группа",
        "начало с хэндпана, затем тяжёлые гитары",
        "Вступление на хэндпане, дальше рок",
        "хэндпан вступление, потом гитары",
    ])
    func aRequestThatOpensWithAnInstrumentIsRead(_ text: String) throws {
        let request = try #require(IntroLead.parse(text), "\(text)")
        #expect(request.id == "hang", "\(text): \(request.id)")
    }

    @Test(arguments: [
        "handpan and bansuri flute", "a rock band with handpan", "ambient handpan meditation", "rock anthem with big guitars",
        "start with a kick drum", "no handpan, start with a piano and then handpan", "хэндпан и флейта бансури", "рок с гитарами",
    ])
    func otherRequestsHaveNoIntroLead(_ text: String) {
        let request = IntroLead.parse(text)
        #expect(request == nil || request?.id != "hang", "\(text): \(String(describing: request))")
        if text.hasPrefix("handpan and") || text.hasPrefix("a rock band") || text.hasPrefix("ambient") || text.hasPrefix("rock") {
            #expect(request == nil, "\(text)")
        }
    }

    @Test func anInstrumentNamedAlsoElsewhereIsForTheWholeSong() {
        #expect(IntroLead.parse("Start with a handpan, and keep the handpan under the whole song") == nil)
    }

    @Test func theInstrumentsWordsAreTakenOutForTheBand() throws {
        let text = "Start with a handpan, then a rock band"
        let request = try #require(IntroLead.parse(text))
        let rest = IntroLead.removing(request, from: text)
        #expect(!rest.contains("handpan") && rest.contains("rock") && rest.contains("start"), "\(rest)")
        #expect(InstrumentRequest.plan(rest)?.chords == nil, "No instrument is named any more")
    }

    @Test func theArpeggioStaysInTheInstrumentsRangeAndOnTheChordsTones() throws {
        let hang = try #require(InstrumentCatalog.entry("hang"))
        let range = hang.comfortable ?? hang.range
        let chord = Chord(root: 2, quality: .minor)
        let notes = IntroLead.arpeggio(chord, from: 0, to: 2 * barTicks, range: range)
        #expect(notes.count == 2 * barTicks / (ppq / 2), "An eighth at a time")
        #expect(notes.allSatisfy { range.contains($0.pitch) && Set([2, 5, 9]).contains($0.pitch % 12) }, "\(notes.map(\.pitch))")
        #expect(notes.allSatisfy { $0.tick + $0.duration <= 2 * barTicks && $0.duration >= 1 })
        #expect(Set(notes.map(\.pitch)).count >= 3, "It moves")
        #expect(notes.first.map { $0.velocity > notes[1].velocity } == true, "The beat leans in")
    }

    static func song(_ words: String, installed: Set<String> = []) throws -> ClaudeBacking.Result {
        var brief = BackingBrief(style: words, keepKeyAndTempo: false, form: .free)
        brief.installedPacks = installed
        return try ClaudeBacking.candidate(try Build67StandInTests.plan(bass: "bass-finger"), brief: brief, project: .demo())
    }

    @Test func theIntroPlaysOnTheRequestedInstrumentAndTheBandRestsInIt() throws {
        let result = try Self.song("Start with a handpan, then a rock band")
        let project = result.project
        let intro = try #require(project.tracks.firstIndex { $0.name == IntroLead.trackName }, "The intro has a track")
        #expect(project.tracks[intro].studioSound == "hang")
        let first = project.sections[0], second = project.sections[1]
        let notes = Compiler.notes(project)
        let heard = notes.filter { $0.track == intro }
        #expect(!heard.isEmpty && heard.allSatisfy { $0.tick < first.length }, "The handpan plays the intro only")
        #expect(notes.filter { $0.tick < first.length && $0.track != intro }.isEmpty, "The band rests in the intro")
        #expect(notes.contains { $0.tick >= second.start && $0.track != intro }, "and plays after it")
        // The handpan does not take the song's chord track.
        #expect(project.tracks.first { $0.role == .harmony }?.studioSound == "electric-overdrive")
        #expect(second.backing?.restingTracks?.contains(project.tracks[intro].id) != true)
        try project.validate()
    }

    @Test func aRequestWithoutAnOpenerAddsNoIntro() throws {
        let result = try Self.song("a rock band with handpan")
        #expect(result.project.tracks.allSatisfy { $0.name != IntroLead.trackName })
        let kept = try Self.song("rock", installed: [])
        #expect(kept.project.tracks.allSatisfy { $0.name != IntroLead.trackName })
    }

    @Test func aKeptSongIsNotGivenAnIntro() throws {
        let brief = BackingBrief(style: "Start with a handpan, then rock", keepKeyAndTempo: true, form: .keep)
        let result = try ClaudeBacking.candidate(try Build67StandInTests.plan(bass: "bass-finger"), brief: brief, project: .demo())
        #expect(result.project.tracks.allSatisfy { $0.name != IntroLead.trackName })
    }

    @Test func partsOutsideTheBackingAreLeftAlone() throws {
        var project = Project.demo()
        let before = project
        let request = try #require(IntroLead.parse("start with a handpan"))
        #expect(!IntroLead.perform(&project, request: request, only: []))
        #expect(project == before)
        #expect(IntroLead.perform(&project, request: request, only: [project.sections[0].id]))
    }
}
