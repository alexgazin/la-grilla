import Foundation
import Testing
@testable import MusicDomain

/// F9: the chord under the playhead and its tones, for the keyboard dots and the piano-roll tints.
struct ChordTonesTests {
    @Test func demoChordsAreFoundBarByBar() {
        let project = Project.demo()
        #expect(ChordTones.chord(at: 0, in: project) == Chord(root: 0))
        #expect(ChordTones.chord(at: barTicks - 1, in: project) == Chord(root: 0))
        #expect(ChordTones.chord(at: barTicks, in: project) == Chord(root: 9, quality: .minor))
        #expect(ChordTones.chord(at: 2 * barTicks + 960, in: project) == Chord(root: 5))
        #expect(ChordTones.chord(at: 4 * barTicks - 1, in: project) == Chord(root: 7))
        #expect(ChordTones.chord(at: 4 * barTicks, in: project) == nil, "Past the end of the song")
        #expect(ChordTones.chord(at: -1, in: project) == nil)
        let timeline = ChordTones.timeline(project)
        #expect(timeline.map(\.range) == [0..<3840, 3840..<7680, 7680..<11520, 11520..<15360])
        #expect(timeline.allSatisfy { $0.transpose == 0 })
    }

    @Test func pitchClassesUseTheChordsOwnNotes() {
        let am = ChordTones.pitchClasses(Chord(root: 9, quality: .minor))
        #expect(am.root == 9 && am.tones == [9, 0, 4])
        // A slash bass is a chord tone; the root stays the chord's root.
        let cOverE = ChordTones.pitchClasses(Chord(root: 0, slashBass: 4))
        #expect(cOverE.root == 0 && cOverE.tones == [0, 4, 7])
        let cOverD = ChordTones.pitchClasses(Chord(root: 0, slashBass: 2))
        #expect(cOverD.tones == [0, 2, 4, 7])
        // An explicit voicing that leaves out the fifth lights only what it plays, plus the root.
        let shell = ChordTones.pitchClasses(Chord(root: 7, quality: .seventh, voicedNotes: [59, 65]))
        #expect(shell.root == 7 && shell.tones == [7, 11, 5])
        let custom = ChordTones.pitchClasses(Chord(root: 2, customIntervals: [0, 5, 7]))
        #expect(custom.root == 2 && custom.tones == [2, 7, 9])
    }

    @Test func highlightFollowsTheSectionKeyShift() {
        var project = Project.demo()
        project.sections[0].transpose = 2
        let span = ChordTones.span(at: barTicks, in: ChordTones.timeline(project))
        #expect(span?.chord == Chord(root: 9, quality: .minor) && span?.transpose == 2)
        let lit = ChordTones.highlight(span!.chord, transpose: span!.transpose)
        #expect(lit == ChordTones.Highlight(root: 11, tones: [11, 2, 6]), "Am a tone up sounds as Bm")
        #expect(lit.isRoot(47) && lit.contains(62) && !lit.contains(60))
        #expect(ChordTones.highlight(Chord(root: 0), transpose: -1) == ChordTones.Highlight(root: 11, tones: [11, 3, 6]))
        #expect(ChordTones.Highlight(root: 0, tones: [4, 7]).tones == [0, 4, 7], "The root is always a tone")
    }

    @Test func repeatsOffsetsAndMutedClipsFollowPlayback() throws {
        var project = Project(name: "Loops", bars: 8)
        project.patterns[0] = Pattern(length: 2 * barTicks, chords: [ChordEvent(tick: 0, chord: Chord(root: 2, quality: .minor)),
                                                                      ChordEvent(tick: barTicks, chord: Chord(root: 7))])
        // A clip of four bars starting one bar into its two-bar pattern: G, Dm, G, Dm.
        project.tracks[0].clips = [Clip(patternID: project.patterns[0].id, start: 0, length: 4 * barTicks)]
        project.tracks[0].clips[0].offset = barTicks
        var muted = Clip(patternID: project.patterns[0].id, start: 4 * barTicks, length: 4 * barTicks)
        muted.muted = true
        project.tracks[0].clips.append(muted)
        let roots = ChordTones.timeline(project).map(\.chord.root)
        #expect(roots == [7, 2, 7, 2])
        #expect(ChordTones.chord(at: barTicks + 10, in: project)?.root == 2)
        #expect(ChordTones.chord(at: 5 * barTicks, in: project) == nil, "A muted clip does not sound")
    }

    @Test func spansInsideAClipAreRelativeAndClipped() {
        let timeline = ChordTones.timeline(Project.demo())
        let spans = ChordTones.spans(in: (barTicks + 1920)..<(3 * barTicks), of: timeline)
        #expect(spans.map(\.range) == [0..<1920, 1920..<5760])
        #expect(spans.map(\.chord.root) == [9, 5])
    }

    @Test func scaleOfTheSongKey() {
        #expect(ChordTones.scale(keyRoot: 0, minor: false) == [0, 2, 4, 5, 7, 9, 11])
        #expect(ChordTones.scale(keyRoot: 9, minor: true) == [9, 11, 0, 2, 4, 5, 7], "A natural minor")
        #expect(ChordTones.scale(keyRoot: 2, minor: true) == [2, 4, 5, 7, 9, 10, 0])
    }

    @Test func summaryNamesTheChordAndItsTonesFromTheRoot() {
        #expect(ChordTones.summary(Chord(root: 2, quality: .minor), keyRoot: 0, minor: false) == "Dm (D F A)")
        #expect(ChordTones.summary(Chord(root: 4), keyRoot: 4, minor: false) == "E (E G♯ B)")
        #expect(ChordTones.summary(Chord(root: 10, quality: .seventh), keyRoot: 5, minor: false) == "B♭7 (B♭ D F A♭)")
        #expect(ChordTones.toneNames(Chord(root: 0, slashBass: 4), keyRoot: 0, minor: false) == ["C", "E", "G"])
        #expect(ChordTones.toneNames(Chord(root: 9, quality: .minor), keyRoot: 0, minor: false, spelling: .sharps) == ["A", "C", "E"])
        #expect(ChordTones.toneNames(Chord(root: 2, quality: .minor), keyRoot: 0, minor: false, spelling: .solfege) == ["Re", "Fa", "La"])
        // Low voicings (octave −1) still lose their octave number only.
        #expect(ChordTones.toneNames(Chord(root: 0, voicedNotes: [0, 4, 7]), keyRoot: 0, minor: false) == ["C", "E", "G"])
    }
}
