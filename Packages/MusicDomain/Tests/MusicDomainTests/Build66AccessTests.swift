import Foundation
import Testing
@testable import MusicDomain

// 66 · Accessibility of the editors: the grid as a table, chord cells, piano-roll fold modes and
// operations, step modes and the words behind them.

@Suite("66 grid as a table: tracks are rows, bars are columns")
struct Build66GridMatrixTests {
    @Test func everyBarSaysItsSectionChordsAndParts() throws {
        let project = Project.demo()
        let matrix = AccessibleGridTable.matrix(project, notes: Compiler.notes(project))
        #expect(matrix.bars.count == project.length / barTicks)
        #expect(matrix.tracks.count == project.tracks.count + (project.audioTracks ?? []).count)
        let second = matrix.bars[1]
        #expect(second.chords == ["Am"])
        #expect(second.parts.contains("drums"))
        #expect(second.label.hasPrefix("Bar 2, \(project.sections[0].name), Am"), "\(second.label)")
        #expect(second.label.contains("drums"))
        // Every track row has one cell per bar; the drum row counts the hits.
        for row in matrix.tracks { #expect(row.cells.count == matrix.bars.count) }
        let drums = try #require(matrix.tracks.first { $0.role == .drums })
        #expect(drums.cells[0].text == "12 hits")
        #expect(drums.label(drums.cells[0]).hasPrefix("Bar 1, "))
        #expect(matrix.sectionStarts.first == 1)
    }

    @Test func mutedAndSoloedPartsAreNotSaidToSound() throws {
        var project = Project.demo()
        project.tracks[1].mute = true
        var matrix = AccessibleGridTable.matrix(project, notes: Compiler.notes(project))
        #expect(!matrix.bars[0].parts.contains("drums"))
        #expect(matrix.tracks[1].muted && matrix.tracks[1].cells[0].text.hasSuffix(", muted"))
        #expect(matrix.bars[0].chords == ["C"])
        project.tracks[1].mute = false
        project.tracks[1].solo = true
        matrix = AccessibleGridTable.matrix(project, notes: Compiler.notes(project))
        #expect(matrix.bars[0].chords.isEmpty, "a drum solo silences the chords")
        #expect(matrix.bars[0].parts == ["drums"])
    }

    @Test func anEmptyBarIsSaidAndListedForItsRotor() throws {
        var project = Project.demo()
        let last = project.length / barTicks
        project.sections.append(Section(name: "Outro", start: project.length, length: barTicks))
        let matrix = AccessibleGridTable.matrix(project, notes: Compiler.notes(project))
        let bar = try #require(matrix.bars.last)
        #expect(bar.bar == last + 1 && bar.isEmpty)
        #expect(bar.label == "Bar \(last + 1), Outro, empty bar")
        #expect(matrix.emptyBars == [last + 1])
        #expect(matrix.sectionStarts.last == last + 1)
        #expect(matrix.chordChanges.prefix(4) == [1, 2, 3, 4])
    }

    @Test func theHarmonyLaneRotorsFindSectionsAndEmptySlots() throws {
        var project = Project.demo()
        let matrix = AccessibleGridTable.matrix(project, notes: Compiler.notes(project))
        let anchors = AccessibleGridTable.harmonyAnchors(project, matrix: matrix)
        #expect(anchors.sections.count == project.sections.count)
        let clip = try #require(project.tracks[0].clips.first)
        #expect(anchors.sections[0].id.hasPrefix(clip.id.uuidString) && anchors.sections[0].label.hasPrefix("Bar 1,"))
        #expect(anchors.empty.isEmpty)
        // A chord removed leaves an empty slot the rotor can reach.
        let index = try #require(project.patterns.firstIndex { $0.id == clip.patternID })
        project.patterns[index].chords.removeAll { $0.tick == barTicks }
        let emptied = AccessibleGridTable.harmonyAnchors(project, matrix: AccessibleGridTable.matrix(project, notes: Compiler.notes(project)))
        #expect(emptied.empty.first?.label.hasPrefix("Bar 2,") == true)
    }

    @Test func partsAreListedInPlainWords() {
        #expect(AccessCopy.list([]) == "")
        #expect(AccessCopy.list(["drums"]) == "drums")
        #expect(AccessCopy.list(["bass", "drums"]) == "bass and drums")
        #expect(AccessCopy.list(["chords", "bass", "drums"]) == "chords, bass and drums")
        var named = Track(role: .melody); named.name = "Lead"
        #expect(AccessibleGridTable.partName(named) == "Lead")
        #expect(AccessibleGridTable.partName(Track(role: .bass)) == "bass")
    }
}

@Suite("66 chord cells: degree, value and the key's chords")
struct Build66ChordCellTests {
    @Test func degreesAreSpokenAsNumbers() {
        #expect(ChordSpeech.degree(Chord(root: 9, quality: .minor), keyRoot: 0, minor: false) == "degree 6")
        #expect(ChordSpeech.degree(Chord(root: 7, quality: .major), keyRoot: 0, minor: false) == "degree 5")
        #expect(ChordSpeech.degree(Chord(root: 10, quality: .major), keyRoot: 0, minor: false) == "degree flat 7")
        let bar = AccessibleGridTable.BarInfo(bar: 9, section: "Chorus", sectionIndex: 1, chords: ["Am7"], parts: ["bass", "drums"])
        #expect(bar.label == "Bar 9, Chorus, Am7, bass and drums")
        #expect(ChordSpeech.value(Chord(root: 9, quality: .m7), bar: bar, keyRoot: 0, minor: false) == "degree 6, Bar 9, Chorus, with bass and drums")
        #expect(ChordSpeech.value(nil, bar: bar, keyRoot: 0, minor: false) == "Bar 9, Chorus, with bass and drums")
    }

    @Test func swipingWalksTheKeysChords() {
        let c = Chord(root: 0, quality: .major)
        let up = ChordStepper.step(c, by: 1, keyRoot: 0, minor: false)
        #expect(up.root == 2 && up.quality == .minor)
        let down = ChordStepper.step(c, by: -1, keyRoot: 0, minor: false)
        #expect(down.root == 11 && down.quality == .dim)
        #expect(ChordStepper.step(nil, by: 1, keyRoot: 0, minor: false) == c)
        // A chord outside the key starts again from the tonic.
        #expect(ChordStepper.step(Chord(root: 1, quality: .major), by: 1, keyRoot: 0, minor: false) == c)
        // Seven steps come back to the start.
        var chord = c
        for _ in 0..<7 { chord = ChordStepper.step(chord, by: 1, keyRoot: 0, minor: false) }
        #expect(chord == c)
    }
}

@Suite("66 piano roll: fold modes, operations and paste preview")
struct Build66PianoRollTests {
    let scale = ChordTones.scale(keyRoot: 0, minor: false)

    @Test func allShowsTwoOctavesOfKeys() {
        let rows = PianoRollFold.all.rows(low: 60, notes: [], scale: scale)
        #expect(rows.pitches.count == 24 && rows.rowHeight == 24 && rows.height == 576)
        #expect(rows.highest == 83 && rows.lowest == 60)
        #expect(rows.y(of: 72) == Double(83 - 72) * 24)
        #expect(rows.pitch(atY: 276) == 72)
    }

    @Test func scaleFoldsAwayKeysOffTheScaleButNeverANote() {
        let rows = PianoRollFold.scale.rows(low: 60, notes: [], scale: scale)
        #expect(rows.pitches.count == 14)
        #expect(rows.pitches.allSatisfy { scale.contains($0 % 12) })
        #expect(rows.rowHeight == 41 && rows.height <= 576)
        let offScale = NoteEvent(tick: 0, pitch: 61)
        let withNote = PianoRollFold.scale.rows(low: 60, notes: [offScale], scale: scale)
        #expect(withNote.contains(61) && withNote.pitches.count == 15)
        // The note touched at y 276 in the all-keys roll (C5) is on the same row folded.
        #expect(rows.pitch(atY: 276) == 72)
    }

    @Test func inUseShowsOnlyThePitchesThePartPlays() {
        let notes = [NoteEvent(tick: 0, pitch: 64), NoteEvent(tick: 480, pitch: 67), NoteEvent(tick: 960, pitch: 64), NoteEvent(tick: 0, pitch: 40)]
        let rows = PianoRollFold.inUse.rows(low: 60, notes: notes, scale: scale)
        #expect(rows.pitches == [67, 64, 40])
        #expect(rows.rowHeight == 48)
        #expect(PianoRollFold.inUse.rows(low: 60, notes: [], scale: scale) == PianoRollFold.scale.rows(low: 60, notes: [], scale: scale))
        #expect(rows.moved(64, rows: 1) == 67 && rows.moved(67, rows: 1) == 67 && rows.moved(64, rows: -5) == 40)
        #expect(rows.moved(65, rows: 0) == 64, "a pitch that is not shown moves from the nearest row")
    }

    @Test func aDragOnFoldedRowsMovesByRows() {
        let note = NoteEvent(tick: 0, duration: 480, pitch: 72)
        let rows = PianoRollFold.scale.rows(low: 60, notes: [note], scale: scale)
        let up = NoteGesturePreview.preview(note, operation: .move, patternLength: barTicks, translationX: 0, translationY: -rows.rowHeight,
                                            barWidth: 240, step: 240, rows: rows)
        #expect(up.pitch == 74)
        // On all keys the folded preview is the classic one, row for semitone.
        let all = PianoRollFold.all.rows(low: 60, notes: [note], scale: scale)
        for (dx, dy) in [(0.0, -48.0), (60, 30), (-30, 300), (120, -400), (13, 11)] {
            let folded = NoteGesturePreview.preview(note, operation: .move, patternLength: barTicks, translationX: dx, translationY: dy, barWidth: 240, step: 240, rows: all)
            let classic = NoteGesturePreview.preview(note, operation: .move, patternLength: barTicks, translationX: dx, translationY: dy, barWidth: 240, step: 240, visiblePitches: 60...83)
            #expect(folded == classic, "\(dx), \(dy)")
        }
        let resized = NoteGesturePreview.preview(note, operation: .resize, patternLength: barTicks, translationX: 60, translationY: 0, barWidth: 240, step: 240, rows: rows)
        #expect(resized.duration == 1440 && resized.pitch == 72)
    }

    @Test func operationButtonsEditTheSelectedNotes() throws {
        let e = NoteEvent(tick: 480, duration: 240, pitch: 64)
        var pattern = Pattern(length: barTicks, notes: [e])
        var selection = NoteOperation.later.apply(to: &pattern, ids: [e.id], step: 240, fold: .all, keyRoot: 0, minor: false)
        #expect(selection == [e.id] && pattern.notes?[0].tick == 720)
        NoteOperation.earlier.apply(to: &pattern, ids: [e.id], step: 480, fold: .all, keyRoot: 0, minor: false)
        #expect(pattern.notes?[0].tick == 240)
        NoteOperation.up.apply(to: &pattern, ids: [e.id], step: 240, fold: .all, keyRoot: 0, minor: false)
        #expect(pattern.notes?[0].pitch == 65)
        NoteOperation.up.apply(to: &pattern, ids: [e.id], step: 240, fold: .scale, keyRoot: 0, minor: false)
        #expect(pattern.notes?[0].pitch == 67, "folded, up is a step of the key")
        NoteOperation.octaveDown.apply(to: &pattern, ids: [e.id], step: 240, fold: .all, keyRoot: 0, minor: false)
        #expect(pattern.notes?[0].pitch == 55)
        NoteOperation.octaveUp.apply(to: &pattern, ids: [e.id], step: 240, fold: .all, keyRoot: 0, minor: false)
        #expect(pattern.notes?[0].pitch == 67)
        selection = NoteOperation.duplicate.apply(to: &pattern, ids: [e.id], step: 240, fold: .all, keyRoot: 0, minor: false)
        let copy = try #require(pattern.notes?.first { selection.contains($0.id) })
        #expect(pattern.notes?.count == 2 && copy.id != e.id && copy.tick == 480 && copy.pitch == 67)
        selection = NoteOperation.delete.apply(to: &pattern, ids: selection, step: 240, fold: .all, keyRoot: 0, minor: false)
        #expect(selection.isEmpty && pattern.notes?.count == 1)
        // Nothing selected: nothing changes.
        let before = pattern
        #expect(NoteOperation.later.apply(to: &pattern, ids: [], step: 240, fold: .all, keyRoot: 0, minor: false).isEmpty && pattern == before)
        #expect(NoteOperation.up.title(fold: .all) == "Up a semitone" && NoteOperation.up.title(fold: .scale) == "Up a step of the key")
    }

    @Test func pastePreviewIsWherePasteWrites() throws {
        let copied = NoteEvent(tick: 0, duration: 480, pitch: 72)
        let selected = NoteEvent(tick: 960, duration: 500, pitch: 60)
        let landing = NotePaste.landing(copied, after: selected, patternLength: barTicks, step: 240)
        #expect(landing.tick == 1440 && landing.pitch == 72 && landing.duration == 480)
        #expect(NotePaste.landing(copied, after: nil, patternLength: barTicks, step: 240).tick == 0)
        #expect(NotePaste.landing(copied, after: NoteEvent(tick: 3600, duration: 240), patternLength: barTicks, step: 240).tick == barTicks - 480)
        var pattern = Pattern(length: barTicks, notes: [selected])
        let id = try #require(try NotePaste.paste(copied, after: selected, into: &pattern, step: 240))
        let pasted = try #require(pattern.notes?.first { $0.id == id })
        #expect(pasted.tick == landing.tick && pasted.pitch == landing.pitch && pasted.duration == landing.duration && id != copied.id)
    }
}

@Suite("66 step sequencer: labelled modes")
struct Build66StepModeTests {
    @Test func editingAValueTurnsTheStepOn() {
        for mode in [StepEditMode.velocity, .chance, .repeats] {
            var pattern = Pattern(length: barTicks)
            StepEditing.apply(StepEditing.tapped(nil, mode: mode, defaultVelocity: 90), pad: 1, tick: 240, in: &pattern)
            #expect(pattern.drums.count == 1, "\(mode) lights an unlit step")
            #expect(StepEditing.adjusted(nil, mode: mode, by: 1, defaultVelocity: 90) != nil)
            #expect(StepEditing.adjusted(nil, mode: mode, by: -1, defaultVelocity: 90) == nil)
        }
        #expect(StepEditing.tapped(nil, mode: .velocity, defaultVelocity: 90) == .write(velocity: 90, probability: nil, ratchet: nil))
        #expect(StepEditing.tapped(nil, mode: .chance, defaultVelocity: 90) == .write(velocity: 90, probability: 75, ratchet: nil))
        #expect(StepEditing.tapped(nil, mode: .repeats, defaultVelocity: 90) == .write(velocity: 90, probability: nil, ratchet: 2))
    }

    @Test func tapsWalkThePresetsAndKeepTheOtherValues() {
        var hit = DrumEvent(tick: 0, pad: 0, velocity: 100)
        hit.probability = 50
        #expect(StepEditing.tapped(hit, mode: .velocity, defaultVelocity: 90) == .write(velocity: 127, probability: 50, ratchet: nil))
        hit.velocity = 127
        #expect(StepEditing.tapped(hit, mode: .velocity, defaultVelocity: 90) == .write(velocity: 40, probability: 50, ratchet: nil))
        #expect(StepEditing.tapped(hit, mode: .chance, defaultVelocity: 90) == .write(velocity: 127, probability: 25, ratchet: nil))
        hit.probability = 25
        #expect(StepEditing.tapped(hit, mode: .chance, defaultVelocity: 90) == .write(velocity: 127, probability: nil, ratchet: nil))
        hit.ratchet = 4
        #expect(StepEditing.tapped(hit, mode: .repeats, defaultVelocity: 90) == .write(velocity: 127, probability: 25, ratchet: nil))
        #expect(StepEditing.tapped(hit, mode: .onOff, defaultVelocity: 90) == .remove)
        #expect(StepEditing.adjusted(hit, mode: .velocity, by: 1, defaultVelocity: 90) == .write(velocity: 127, probability: 25, ratchet: 4))
        #expect(StepEditing.adjusted(hit, mode: .chance, by: 1, defaultVelocity: 90) == .write(velocity: 127, probability: 50, ratchet: 4))
        #expect(StepEditing.adjusted(hit, mode: .repeats, by: -1, defaultVelocity: 90) == .write(velocity: 127, probability: 25, ratchet: 3))
        #expect(StepEditing.adjusted(hit, mode: .onOff, by: -1, defaultVelocity: 90) == .remove)
    }

    @Test func applyWritesOneHitPerPadAndTick() {
        var pattern = Pattern(length: barTicks)
        StepEditing.apply(.write(velocity: 80, probability: 75, ratchet: 3), pad: 2, tick: 480, in: &pattern)
        StepEditing.apply(.write(velocity: 120, probability: nil, ratchet: nil), pad: 2, tick: 480, in: &pattern)
        #expect(pattern.drums.count == 1 && pattern.drums[0].velocity == 120 && pattern.drums[0].probability == nil && pattern.drums[0].ratchet == nil)
        StepEditing.apply(.remove, pad: 2, tick: 480, in: &pattern)
        #expect(pattern.drums.isEmpty)
    }

    @Test func valuesAreSpokenAndShownInFull() {
        var hit = DrumEvent(tick: 0, pad: 0, velocity: 100)
        #expect(StepEditing.spokenValue(nil, mode: .velocity) == "Off")
        #expect(StepEditing.spokenValue(hit, mode: .onOff) == "On")
        #expect(StepEditing.spokenValue(hit, mode: .velocity) == "On, velocity 100")
        #expect(StepEditing.spokenValue(hit, mode: .chance) == "On, chance 100%")
        #expect(StepEditing.spokenValue(hit, mode: .repeats) == "On, once")
        hit.ratchet = 3; hit.probability = 75
        #expect(StepEditing.spokenValue(hit, mode: .repeats) == "On, 3 times")
        #expect(StepEditing.shortValue(hit, mode: .chance) == "75%" && StepEditing.shortValue(hit, mode: .repeats) == "×3")
        #expect(StepEditing.shortValue(hit, mode: .onOff) == nil)
        #expect(StepEditMode.allCases.map(\.title) == ["On/Off", "Velocity", "Chance", "Repeats"])
        #expect(StepDivision.eighthTriplet.fullName == "1/8 triplet" && StepDivision.sixteenthTriplet.fullName == "1/16 triplet")
        #expect(StepDivision.sixteenth.fullName == "1/16")
        #expect(NoteRepeat.Rate.eighthTriplet.fullName == "1/8 triplet" && NoteRepeat.Rate.thirtySecond.fullName == "1/32")
        #expect(SpokenLevel.pan(0) == "centre" && SpokenLevel.pan(-0.5) == "25 left" && SpokenLevel.pan(0.8) == "40 right")
        #expect(SpokenLevel.decibels(-6) == "-6.0 decibels")
    }
}

@Suite("66 Access strings")
struct Build66AccessStringsTests {
    static func table(_ language: String) throws -> [String: String] {
        let url = SoundRealismCompatibilityTests.repository.appendingPathComponent("Resources/\(language).lproj/Access.strings")
        let value = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        return try #require(value as? [String: String])
    }

    @Test func russianAndEnglishHaveTheSameKeysAndFormats() throws {
        let en = try Self.table("en"), ru = try Self.table("ru")
        #expect(Set(en.keys) == Set(ru.keys))
        let placeholder = try NSRegularExpression(pattern: "%(?:lld|@|\\.1f|%)")
        func formats(_ text: String) -> [String] {
            placeholder.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { (text as NSString).substring(with: $0.range) }
        }
        for (key, value) in en { #expect(value == key, "English values are their keys: \(key)") }
        for (key, value) in ru { #expect(formats(key) == formats(value), "placeholders of \(key)") }
    }

    /// Every literal read through `AccessCopy.text` or `AccessCopy.format` (ternaries included) is in the table.
    @Test func everyKeyTheCodeReadsIsInTheTable() throws {
        let en = try Self.table("en")
        let root = SoundRealismCompatibilityTests.repository
        var checked = 0
        for folder in ["App", "App/Tablet", "Features", "Packages/MusicDomain/Sources/MusicDomain"] {
            let directory = root.appendingPathComponent(folder)
            for file in try FileManager.default.contentsOfDirectory(atPath: directory.path) where file.hasSuffix(".swift") {
                let source = Array(try String(contentsOf: directory.appendingPathComponent(file), encoding: .utf8))
                for key in Self.keys(in: source) {
                    #expect(en[key] != nil, "\(file): “\(key)” is not in Access.strings")
                    checked += 1
                }
            }
        }
        #expect(checked >= 40)
    }

    /// The string literals of the first argument of each `AccessCopy.text(` / `AccessCopy.format(` call.
    static func keys(in source: [Character]) -> [String] {
        var result: [String] = []
        let text = String(source)
        for marker in ["AccessCopy.text(", "AccessCopy.format("] {
            var search = text.startIndex
            while let found = text.range(of: marker, range: search..<text.endIndex) {
                search = found.upperBound
                var index = found.upperBound, depth = 0, literal: String?, escaped = false
                while index < text.endIndex {
                    let char = text[index]
                    if var current = literal {
                        if escaped { current.append(char); escaped = false; literal = current }
                        else if char == "\\" { escaped = true; current.append(char); literal = current }
                        else if char == "\"" { result.append(current.replacingOccurrences(of: "\\\"", with: "\"")); literal = nil }
                        else { current.append(char); literal = current }
                    } else if char == "\"" { literal = "" }
                    else if char == "(" || char == "[" { depth += 1 }
                    else if char == ")" || char == "]" { if depth == 0 { break }; depth -= 1 }
                    else if char == "," && depth == 0 { break }
                    index = text.index(after: index)
                }
            }
        }
        return result.filter { $0 != "\\(" }
    }
}
