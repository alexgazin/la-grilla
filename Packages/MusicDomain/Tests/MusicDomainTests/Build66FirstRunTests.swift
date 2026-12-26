import Testing
import Foundation
@testable import MusicDomain

/// 66 · K: the first run opens on a playing loop (not a form), four starters are one tap away, an empty part offers
/// progressions to hear, the lock screen skips by section, and Capture keeps keys played without Record.
struct Build66FirstRunTests {
    // MARK: Song starters

    @Test(arguments: SongStarter.allCases)
    func eachStarterIsAValidEditableSongWithChordsBeatAndBass(_ starter: SongStarter) throws {
        let project = try SongStarters.make(starter)
        try project.validate()
        #expect(project.name == starter.title)
        #expect(project.bpm == starter.bpm)
        #expect(project.keyRoot == starter.keyRoot && !project.minor)
        #expect(project.sections.count == 1)
        #expect(project.length == starter.bars.count * barTicks)
        // A chord on every bar, in the starter's order.
        let chords = project.patterns[0].chords.sorted { $0.tick < $1.tick }
        #expect(chords.map(\.tick) == (0..<starter.bars.count).map { $0 * barTicks })
        #expect(chords.map { ($0.chord.root - starter.keyRoot + 12) % 12 } == starter.bars.map { $0.offset })
        #expect(chords.map(\.chord.quality) == starter.bars.map { $0.quality })
        // A beat in every bar, kick on the downbeat, and the editable root bass.
        for bar in 0..<starter.bars.count {
            #expect(project.patterns[1].drums.contains { $0.tick == bar * barTicks && $0.pad == 0 })
        }
        #expect(project.tracks.contains { $0.role == .bass })
        // It sounds: the compiler turns it into notes, and it survives a save (JSON round trip).
        #expect(!Compiler.notes(project).isEmpty)
        let decoded = try JSONDecoder().decode(Project.self, from: try JSONEncoder().encode(project))
        #expect(decoded == project)
    }

    @Test func popInFourChordsIsOneFiveSixFourInC() throws {
        let project = try SongStarters.make(.popFour)
        let names = project.patterns[0].chords.map { MusicalNotation.chordSymbol($0.chord, keyRoot: 0, minor: false) }
        #expect(names == ["C", "G", "Am", "F"])
        #expect(project.length == 4 * barTicks, "The first sound is a 4-bar loop")
    }

    @Test func twelveBarBluesHasTheClassicForm() throws {
        let project = try SongStarters.make(.blues12)
        #expect(project.length == 12 * barTicks)
        let roots = project.patterns[0].chords.map { ($0.chord.root - 9 + 12) % 12 }
        #expect(roots == [0, 0, 0, 0, 5, 5, 0, 0, 7, 5, 0, 7])
        #expect(project.patterns[0].chords.allSatisfy { $0.chord.quality == .seventh })
    }

    @Test func aStarterTakesAnotherKeyAndATranslatedName() throws {
        let project = try SongStarters.make(.lofi, name: "  Лоу-фай  ", keyRoot: 14)
        #expect(project.name == "Лоу-фай")
        #expect(project.keyRoot == 2)
        #expect(project.patterns[0].chords.first?.chord.root == 2)
        #expect(project.patterns[0].chords.first?.chord.quality == .maj7)
    }

    @Test func startersDifferInTempoAndFeel() throws {
        let tempos = Set(SongStarter.allCases.map(\.bpm))
        #expect(tempos.count == SongStarter.allCases.count)
        // The ballad is half time: its snare is on beat three, never two or four.
        let ballad = try SongStarters.make(.ballad)
        let snares = ballad.patterns[1].drums.filter { $0.pad == 1 }.map { $0.tick % barTicks }
        #expect(Set(snares) == [2 * ppq])
    }

    // MARK: Starter progressions on an empty part

    @Test func threeProgressionsForEachMode() {
        #expect(StarterProgression.offered(minor: false).count == 3)
        #expect(StarterProgression.offered(minor: true).count == 3)
        #expect(StarterProgression.offered(minor: false).first?.numerals == "I–V–vi–IV")
        #expect(StarterProgression.offered(minor: true).first?.numerals == "i–VI–III–VII")
    }

    @Test func aProgressionIsSpelledInTheSongsKey() {
        let pop = StarterProgression.major[0]
        #expect(pop.label(keyRoot: 0, minor: false) == "C · G · Am · F")
        #expect(pop.label(keyRoot: 7, minor: false) == "G · D · Em · C")
        let epic = StarterProgression.minor[0]
        #expect(epic.label(keyRoot: 9, minor: true) == "Am · F · C · G")
    }

    @Test func applyingFillsAnEmptyPartABarAChordToItsEnd() throws {
        var project = Project(name: "Blank", bars: 8)
        project.keyRoot = 2
        let section = project.sections[0]
        try StarterProgression.major[0].apply(to: &project, sectionID: section.id)
        try project.validate()
        let events = Arrangement.harmony(project, section: section)
        #expect(events.count == 8)
        #expect(events.map(\.tick) == (0..<8).map { $0 * barTicks })
        #expect(events.allSatisfy { $0.duration == barTicks })
        // D · A · Bm · G, twice.
        #expect(events.map(\.chord.root) == [2, 9, 11, 7, 2, 9, 11, 7])
        #expect(events[2].chord.quality == .minor)
    }

    @Test func aLockedHarmonyIsNotOverwritten() {
        var project = Project(name: "Blank", bars: 4)
        project.tracks[0].locked = true
        #expect(throws: (any Error).self) { try StarterProgression.major[1].apply(to: &project, sectionID: project.sections[0].id) }
        #expect(project.patterns[0].chords.isEmpty)
    }

    // MARK: First run

    @Test func theFirstRunOpensOnAPlayingLoopNotAForm() {
        let fresh = FirstRunPolicy.Context(welcomeCompleted: false, respectsWelcome: true)
        #expect(FirstRunPolicy.opening(fresh) == .playingLoop(autoplay: true))
    }

    @Test func itNeverCutsIntoOtherAudioOrVoiceOver() {
        var context = FirstRunPolicy.Context(welcomeCompleted: false, respectsWelcome: true, otherAudioPlaying: true)
        #expect(FirstRunPolicy.opening(context) == .playingLoop(autoplay: false), "Another app's music keeps playing; the card offers Play")
        context.otherAudioPlaying = false; context.voiceOverRunning = true
        #expect(FirstRunPolicy.opening(context) == .playingLoop(autoplay: false), "VoiceOver speech is not covered by music")
    }

    @Test func laterLaunchesUITestsAndErrorsOpenTheStudio() {
        #expect(FirstRunPolicy.opening(.init(welcomeCompleted: true, respectsWelcome: true)) == .studio)
        #expect(FirstRunPolicy.opening(.init(welcomeCompleted: false, respectsWelcome: false)) == .studio,
                "UI tests that do not ask for the first run start as before")
        #expect(FirstRunPolicy.opening(.init(welcomeCompleted: false, respectsWelcome: true, notice: true)) == .studio,
                "A bootstrap or audio error keeps its recovery visible")
        #expect(FirstRunPolicy.opening(.init(welcomeCompleted: false, respectsWelcome: true, freshLibrary: false)) == .studio,
                "Someone with songs of their own opens on their work, not on a loop they did not start")
    }

    @Test func theWelcomeSheetOpensOnlyWhenAskedFor() {
        #expect(FirstRunPolicy.opening(.init(welcomeCompleted: true, respectsWelcome: true, showWelcome: true)) == .welcomeSheet)
        #expect(FirstRunPolicy.opening(.init(welcomeCompleted: false, respectsWelcome: true, showWelcome: true, notice: true)) == .studio)
    }

    // MARK: Section skipping (Now Playing next / previous)

    static func sections() -> [Section] {
        [Section(name: "Intro", start: 0, length: 4 * barTicks), Section(name: "Verse", start: 4 * barTicks, length: 8 * barTicks),
         Section(name: "Chorus", start: 12 * barTicks, length: 8 * barTicks)]
    }

    @Test func nextGoesToTheFollowingSectionAndStopsAtTheLast() {
        let sections = Self.sections()
        #expect(SectionNavigation.target(from: 0, step: 1, sections: sections) == 1)
        #expect(SectionNavigation.target(from: 5 * barTicks, step: 1, sections: sections) == 2)
        #expect(SectionNavigation.target(from: 13 * barTicks, step: 1, sections: sections) == nil)
    }

    @Test func previousRestartsTheSectionOrStepsBackLikeAPlayer() {
        let sections = Self.sections()
        // Two bars into the verse: back to the verse's start.
        #expect(SectionNavigation.target(from: 6 * barTicks, step: -1, sections: sections) == 1)
        // Just after the verse began: the intro.
        #expect(SectionNavigation.target(from: 4 * barTicks + ppq, step: -1, sections: sections) == 0)
        #expect(SectionNavigation.target(from: 0, step: -1, sections: sections) == 0)
        #expect(SectionNavigation.target(from: 0, step: 1, sections: []) == nil)
    }

    @Test func theSectionAtATickCoversTheEdges() {
        let sections = Self.sections()
        #expect(SectionNavigation.index(at: 4 * barTicks, in: sections) == 1)
        #expect(SectionNavigation.index(at: 4 * barTicks - 1, in: sections) == 0)
        #expect(SectionNavigation.index(at: 99 * barTicks, in: sections) == 2)
        #expect(SectionNavigation.index(at: -10, in: sections) == 0)
    }

    // MARK: Capture

    @Test func capturedNotesOverTheTransportKeepTheirPlaceInThePart() {
        var buffer = NoteCaptureBuffer()
        // 120 BPM: a quarter is 0.5 s. A part of 4 bars starting at bar 5.
        let start = 4 * barTicks
        buffer.receive(pitch: 60, down: true, time: 10, tick: start + ppq)
        buffer.receive(pitch: 60, down: false, time: 10.5, tick: start + 2 * ppq)
        buffer.receive(pitch: 64, down: true, velocity: 90, time: 11, tick: start + 3 * ppq)
        buffer.receive(pitch: 64, down: false, time: 11.25, tick: nil)
        let notes = buffer.capture(lastSeconds: 8, now: 12, bpm: 120, partStart: start, length: 4 * barTicks)
        #expect(notes.map(\.tick) == [ppq, 3 * ppq])
        #expect(notes.map(\.pitch) == [60, 64])
        #expect(notes.map(\.duration) == [ppq, ppq / 2])
        #expect(notes[1].velocity == 90)
    }

    @Test func aLaterLoopPassReplacesTheSameNoteAndWrapsIntoThePart() {
        var buffer = NoteCaptureBuffer()
        let length = 2 * barTicks
        // A 2-bar loop at bar 1; the transport's tick is the song position (the loop wraps back to 0).
        buffer.receive(pitch: 67, down: true, velocity: 60, time: 1, tick: ppq)
        buffer.receive(pitch: 67, down: false, time: 1.2, tick: nil)
        buffer.receive(pitch: 67, down: true, velocity: 110, time: 5, tick: ppq)
        buffer.receive(pitch: 67, down: false, time: 5.4, tick: nil)
        // A tick past the part (a loop of the whole song) wraps by the part's length.
        buffer.receive(pitch: 72, down: true, time: 6, tick: length + 2 * ppq)
        buffer.receive(pitch: 72, down: false, time: 6.5, tick: nil)
        let notes = buffer.capture(lastSeconds: 10, now: 7, bpm: 120, partStart: 0, length: length)
        #expect(notes.count == 2)
        #expect(notes[0].pitch == 67 && notes[0].velocity == 110, "The later pass wins")
        #expect(notes[1].tick == 2 * ppq)
    }

    @Test func notesPlayedWithTheTransportStoppedStartThePart() {
        var buffer = NoteCaptureBuffer()
        buffer.receive(pitch: 60, down: true, time: 100, tick: nil)
        buffer.receive(pitch: 60, down: false, time: 100.5, tick: nil)
        buffer.receive(pitch: 62, down: true, time: 101, tick: nil)
        buffer.receive(pitch: 62, down: false, time: 101.5, tick: nil)
        // 60 BPM: one beat a second.
        let notes = buffer.capture(lastSeconds: 30, now: 102, bpm: 60, partStart: 4 * barTicks, length: barTicks)
        #expect(notes.map(\.tick) == [0, ppq])
        #expect(notes.map(\.duration) == [ppq / 2, ppq / 2])
        // Beyond the part's length nothing is invented or wrapped.
        let short = buffer.capture(lastSeconds: 30, now: 102, bpm: 60, partStart: 0, length: ppq / 2)
        #expect(short.map(\.pitch) == [60])
    }

    @Test func theWindowKeepsOnlyTheLastPassAndHeldKeysEndNow() {
        var buffer = NoteCaptureBuffer()
        buffer.receive(pitch: 50, down: true, time: 0, tick: 0)
        buffer.receive(pitch: 50, down: false, time: 0.5, tick: nil)
        buffer.receive(pitch: 55, down: true, time: 9, tick: ppq)
        let notes = buffer.capture(lastSeconds: NoteCaptureBuffer.seconds(bars: 2, bpm: 120), now: 10, bpm: 120, partStart: 0, length: 2 * barTicks)
        #expect(notes.map(\.pitch) == [55], "Only the last two bars (4 s) count")
        #expect(notes.first?.duration == 2 * ppq, "A held key ends at the capture")
        #expect(NoteCaptureBuffer.seconds(bars: 2, bpm: 120) == 4)
    }

    /// 85: 4 bars at 120 BPM are 8 s; the button is tapped a minute later.
    @Test func aPauseBeforeTheTapLosesNothing() {
        var buffer = NoteCaptureBuffer()
        buffer.receive(pitch: 60, down: true, time: 80, tick: nil)
        buffer.receive(pitch: 60, down: false, time: 80.5, tick: nil)
        buffer.receive(pitch: 64, down: true, time: 100, tick: nil)
        buffer.receive(pitch: 64, down: false, time: 100.5, tick: nil)
        buffer.receive(pitch: 67, down: true, time: 101, tick: nil)
        buffer.receive(pitch: 67, down: false, time: 101.5, tick: nil)
        let notes = buffer.capture(lastSeconds: 8, now: 160, bpm: 120, partStart: 0, length: 4 * barTicks)
        #expect(notes.map(\.pitch) == [64, 67], "The last pass, without the key of twenty seconds before it")
        #expect(notes.map(\.tick) == [0, 2 * ppq])
    }

    @Test func itKeepsFiveMinutesAndABoundedNumberOfNotes() {
        var buffer = NoteCaptureBuffer(capacity: 8)
        for index in 0..<20 {
            let time = Double(index)
            buffer.receive(pitch: 60 + index % 12, down: true, time: time, tick: nil)
            buffer.receive(pitch: 60 + index % 12, down: false, time: time + 0.25, tick: nil)
        }
        #expect(buffer.notes.count == 8)
        #expect(buffer.notes.first?.start == 12)
        // Ten minutes later only the new note remains.
        buffer.receive(pitch: 70, down: true, time: 700, tick: nil)
        buffer.receive(pitch: 70, down: false, time: 700.5, tick: nil)
        #expect(buffer.notes.map(\.pitch) == [70])
        buffer.releaseAll(at: 701)
        buffer.clear()
        #expect(buffer.isEmpty)
        #expect(buffer.capture(lastSeconds: 60, now: 701, bpm: 120, partStart: 0, length: barTicks).isEmpty)
    }

    @Test func aKeyStruckAgainEndsItsPreviousNote() {
        var buffer = NoteCaptureBuffer()
        buffer.receive(pitch: 60, down: true, time: 0, tick: 0)
        buffer.receive(pitch: 60, down: true, time: 0.5, tick: ppq)
        buffer.receive(pitch: 60, down: false, time: 1, tick: nil)
        #expect(buffer.notes.count == 2)
        #expect(buffer.notes[0].end == 0.5)
        buffer.receive(pitch: 200, down: true, time: 2, tick: 0)
        #expect(buffer.notes.count == 2, "Out-of-range pitches are ignored")
    }
}
