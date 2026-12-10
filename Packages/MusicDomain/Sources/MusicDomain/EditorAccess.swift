import Foundation

// 66 · Accessibility of the editors (design guidelines, December 2026): what VoiceOver says in the
// grid, the piano roll and the step editor, and the editing rules behind their buttons and actions.
// The words live in the Access table (Localizable.strings is frozen since build 60).

/// Words of the build-66 accessibility layer, read from `Access.strings`.
public enum AccessCopy {
    public static func text(_ key: String) -> String { NSLocalizedString(key, tableName: "Access", bundle: .main, comment: "") }
    public static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: Locale.current, arguments: arguments)
    }
    /// "drums", "bass and drums", "chords, bass and drums".
    public static func list(_ items: [String]) -> String {
        switch items.count {
        case 0: return ""
        case 1: return items[0]
        default: return format("%@ and %@", items.dropLast().joined(separator: ", "), items[items.count - 1])
        }
    }
}

// MARK: - The grid as a table: tracks are rows, bars are columns

extension AccessibleGridTable {
    /// One bar of the song as VoiceOver reads it: "Bar 9, Chorus, Am7, bass and drums".
    public struct BarInfo: Equatable, Identifiable, Sendable {
        /// 1-based.
        public var bar: Int
        public var section: String
        /// Index of the bar's section in the song (for the Sections rotor).
        public var sectionIndex: Int
        /// The chords that sound in the bar, spelled, in order.
        public var chords: [String]
        /// The other parts that sound in the bar ("bass", "drums", a melody's name, an audio track's name).
        public var parts: [String]
        public var id: Int { bar }
        public var isEmpty: Bool { chords.isEmpty && parts.isEmpty }
        public var label: String {
            let head = String(format: NSLocalizedString("Bar %lld, %@", comment: "Grid table"), Int64(bar), section)
            if isEmpty { return head + ", " + AccessCopy.text("empty bar") }
            return ([head] + chords + (parts.isEmpty ? [] : [AccessCopy.list(parts)])).joined(separator: ", ")
        }
    }

    /// What one track does in one bar: "Drums: 12 hits".
    public struct TrackCell: Equatable, Identifiable, Sendable {
        public var bar: Int
        public var text: String
        public var sounding: Bool
        public var id: Int { bar }
    }

    public struct TrackRow: Equatable, Identifiable, Sendable {
        public var id: String
        public var name: String
        /// Nil for an audio track.
        public var role: TrackRole?
        public var muted: Bool
        public var cells: [TrackCell]
        public func label(_ cell: TrackCell) -> String {
            AccessCopy.format("Bar %lld, %@: %@", cell.bar, name, cell.text)
        }
    }

    public struct Matrix: Equatable, Sendable {
        public var bars: [BarInfo]
        public var tracks: [TrackRow]
        public init(bars: [BarInfo], tracks: [TrackRow]) { self.bars = bars; self.tracks = tracks }
        /// First bar of each section (1-based), for the Sections rotor.
        public var sectionStarts: [Int] { bars.filter { $0.bar == 1 || bars[$0.bar - 2].sectionIndex != $0.sectionIndex }.map(\.bar) }
        public var emptyBars: [Int] { bars.filter(\.isEmpty).map(\.bar) }
        /// Bars where the chord changes (a new chord starts sounding), for the Chord changes rotor.
        public var chordChanges: [Int] {
            var result: [Int] = [], previous: String?
            for bar in bars { if let first = bar.chords.first, first != previous || bar.chords.count > 1 { result.append(bar.bar) }; previous = bar.chords.last ?? previous }
            return result
        }
    }

    /// The spoken name of a part: "chords", "drums", "bass", "melody", or the track's own name.
    public static func partName(_ track: Track) -> String {
        if let name = track.name, !name.isEmpty { return name }
        switch track.role {
        case .harmony: return AccessCopy.text("chords")
        case .drums: return AccessCopy.text("drums")
        case .bass: return AccessCopy.text("bass")
        case .melody: return AccessCopy.text("melody")
        }
    }

    /// The song as a table for VoiceOver. `notes` is the compiled song (`Compiler.notes`), passed in so
    /// the grid's cached compilation is reused; muted parts (and parts silenced by a solo) do not sound.
    public static func matrix(_ project: Project, notes: [CompiledNote], spelling: (Chord) -> String = { $0.symbol }) -> Matrix {
        let barCount = max(1, project.length / barTicks)
        let audio = project.audioTracks ?? []
        let anySolo = project.tracks.contains(where: \.solo) || audio.contains(where: \.solo)
        func audible(mute: Bool, solo: Bool) -> Bool { anySolo ? solo : !mute }
        // Starts and sounding bars of every MIDI track.
        var starts = Array(repeating: Array(repeating: 0, count: barCount), count: project.tracks.count)
        var sounding = Array(repeating: Array(repeating: false, count: barCount), count: project.tracks.count)
        for note in notes where project.tracks.indices.contains(note.track) {
            let first = note.tick / barTicks
            guard first >= 0, first < barCount else { continue }
            starts[note.track][first] += 1
            let last = min(barCount - 1, max(first, (note.tick + max(1, note.duration) - 1) / barTicks))
            for bar in first...last { sounding[note.track][bar] = true }
        }
        // Chords that sound in each bar (spans overlap the bar), spelled once.
        var chords = Array(repeating: [String](), count: barCount)
        let harmonyIndex = project.tracks.firstIndex { $0.role == .harmony }
        let harmonyAudible = harmonyIndex.map { audible(mute: project.tracks[$0].mute, solo: project.tracks[$0].solo) } ?? false
        for span in ChordTones.timeline(project) {
            let name = spelling(span.chord)
            let first = max(0, span.range.lowerBound / barTicks), last = min(barCount - 1, (span.range.upperBound - 1) / barTicks)
            guard first <= last else { continue }
            for bar in first...last where chords[bar].last != name { chords[bar].append(name) }
        }
        var bars: [BarInfo] = []
        for bar in 0..<barCount {
            let start = bar * barTicks
            let sectionIndex = project.sections.firstIndex { $0.start <= start && start < $0.start + $0.length } ?? -1
            let section = sectionIndex >= 0 ? project.sections[sectionIndex].name : ""
            var parts: [String] = []
            for (index, track) in project.tracks.enumerated() where track.role != .harmony && sounding[index][bar] && audible(mute: track.mute, solo: track.solo) {
                let name = partName(track)
                if !parts.contains(name) { parts.append(name) }
            }
            for track in audio where audible(mute: track.mute, solo: track.solo) && track.clips.contains(where: { $0.start < start + barTicks && $0.end(bpm: project.bpm) > start }) {
                if !parts.contains(track.name) { parts.append(track.name) }
            }
            bars.append(BarInfo(bar: bar + 1, section: section, sectionIndex: sectionIndex, chords: harmonyAudible ? chords[bar] : [], parts: parts))
        }
        var rows: [TrackRow] = []
        for (index, track) in project.tracks.enumerated() {
            let muted = !audible(mute: track.mute, solo: track.solo)
            let cells = (0..<barCount).map { bar -> TrackCell in
                var text: String
                switch track.role {
                case .harmony: text = chords[bar].isEmpty ? NSLocalizedString("no chord", comment: "Grid table") : chords[bar].joined(separator: ", ")
                case .drums: text = String(format: NSLocalizedString("%lld hits", comment: "Grid table"), Int64(starts[index][bar]))
                case .bass, .melody: text = sounding[index][bar] ? String(format: NSLocalizedString("%lld notes", comment: "Grid table"), Int64(starts[index][bar])) : AccessCopy.text("rest")
                }
                if muted { text += ", " + AccessCopy.text("muted") }
                return TrackCell(bar: bar + 1, text: text, sounding: sounding[index][bar] && !muted)
            }
            rows.append(TrackRow(id: track.id.uuidString, name: track.displayName, role: track.role, muted: muted, cells: cells))
        }
        for track in audio {
            let muted = !audible(mute: track.mute, solo: track.solo)
            let cells = (0..<barCount).map { bar -> TrackCell in
                let start = bar * barTicks
                let plays = track.clips.contains { $0.start < start + barTicks && $0.end(bpm: project.bpm) > start }
                var text = AccessCopy.text(plays ? "audio" : "no audio")
                if muted { text += ", " + AccessCopy.text("muted") }
                return TrackCell(bar: bar + 1, text: text, sounding: plays && !muted)
            }
            rows.append(TrackRow(id: track.id.uuidString, name: track.name, role: nil, muted: muted, cells: cells))
        }
        return Matrix(bars: bars, tracks: rows)
    }
}

extension AccessibleGridTable {
    /// A chord tile of the grid's harmony lane, for its rotors (`id` is the tile's `ArrangementChordSlice.id`).
    public struct Anchor: Equatable, Identifiable, Sendable {
        public var id: String
        public var label: String
    }

    /// The first tile of each section (Sections rotor) and every empty tile (Empty bars rotor), in song order.
    public static func harmonyAnchors(_ project: Project, matrix: Matrix) -> (sections: [Anchor], empty: [Anchor]) {
        guard let track = project.tracks.first(where: { $0.role == .harmony }) else { return ([], []) }
        var slices: [ArrangementChordSlice] = []
        for clip in track.clips {
            guard let pattern = project.patterns.first(where: { $0.id == clip.patternID }) else { continue }
            slices += ClipEditing.chordSlices(clip: clip, pattern: pattern)
        }
        slices.sort { $0.timelineTick < $1.timelineTick }
        func barLabel(_ tick: Int) -> String {
            let index = tick / barTicks
            return matrix.bars.indices.contains(index) ? matrix.bars[index].label : ""
        }
        var sections: [Anchor] = []
        for section in project.sections {
            if let first = slices.first(where: { $0.timelineTick >= section.start && $0.timelineTick < section.start + section.length }) {
                sections.append(Anchor(id: first.id, label: barLabel(first.timelineTick)))
            }
        }
        let empty = slices.filter { $0.event == nil }.map { Anchor(id: $0.id, label: barLabel($0.timelineTick)) }
        return (sections, empty)
    }
}

// MARK: - Chord cells

public enum ChordSpeech {
    /// "degree 6", "degree flat 7", "degree sharp 4" (the roman numeral of `MusicalNotation.degreeSymbol`, spoken).
    public static func degree(_ chord: Chord, keyRoot: Int, minor: Bool) -> String {
        let symbol = MusicalNotation.degreeSymbol(chord, keyRoot: keyRoot, minor: minor)
        var accidental = ""
        var rest = Substring(symbol)
        while let first = rest.first, first == "♭" || first == "♯" {
            let isFlat = first == "♭"
            accidental = AccessCopy.text(isFlat ? "flat" : "sharp"); rest = rest.dropFirst()
        }
        let numeral = String(rest.prefix { "IViv".contains($0) }).uppercased()
        let numbers = ["I": 1, "II": 2, "III": 3, "IV": 4, "V": 5, "VI": 6, "VII": 7]
        let number = numbers[numeral].map(String.init) ?? numeral
        return AccessCopy.format("degree %@", accidental.isEmpty ? number : accidental + " " + number)
    }

    /// The value of a chord cell: "degree 6, Bar 9, Chorus, with bass and drums".
    public static func value(_ chord: Chord?, bar: AccessibleGridTable.BarInfo?, keyRoot: Int, minor: Bool) -> String {
        var parts: [String] = []
        if let chord { parts.append(degree(chord, keyRoot: keyRoot, minor: minor)) }
        if let bar {
            parts.append(String(format: NSLocalizedString("Bar %lld, %@", comment: "Grid table"), Int64(bar.bar), bar.section))
            if !bar.parts.isEmpty { parts.append(AccessCopy.format("with %@", AccessCopy.list(bar.parts))) }
        }
        return parts.joined(separator: ", ")
    }
}

/// VoiceOver's swipe up and down on a chord cell: the key's chords in turn (I ii iii IV V vi vii°).
public enum ChordStepper {
    /// The next (`by` > 0) or previous diatonic triad after `chord`. A chord outside the key starts
    /// from the tonic going up and from the seventh degree going down; nil starts on the tonic.
    public static func step(_ chord: Chord?, by direction: Int, keyRoot: Int, minor: Bool) -> Chord {
        let diatonic = SongFormBrief.diatonic(keyRoot: keyRoot, minor: minor)
        guard !diatonic.isEmpty else { return chord ?? Chord(root: keyRoot, quality: minor ? .minor : .major) }
        guard let chord else { return diatonic[0] }
        if let index = diatonic.firstIndex(where: { $0.root % 12 == ((chord.root % 12) + 12) % 12 && $0.quality == chord.quality }) {
            return diatonic[((index + (direction >= 0 ? 1 : -1)) % diatonic.count + diatonic.count) % diatonic.count]
        }
        return direction >= 0 ? diatonic[0] : diatonic[diatonic.count - 1]
    }
}

// MARK: - Piano roll: fold modes

/// The pitch rows of the piano roll, top (highest) to bottom.
public struct PianoRollRows: Equatable, Sendable {
    public let pitches: [Int]
    public let rowHeight: Double
    public init(pitches: [Int], rowHeight: Double) { self.pitches = pitches; self.rowHeight = rowHeight }
    public var height: Double { Double(pitches.count) * rowHeight }
    public var lowest: Int { pitches.last ?? 0 }
    public var highest: Int { pitches.first ?? 127 }
    public func row(of pitch: Int) -> Int? { pitches.firstIndex(of: pitch) }
    public func contains(_ pitch: Int) -> Bool { pitches.contains(pitch) }
    /// Top of the row of `pitch` (nil when the row is folded away).
    public func y(of pitch: Int) -> Double? { row(of: pitch).map { Double($0) * rowHeight } }
    /// The pitch of the row at `y`, clamped to the first and last rows.
    public func pitch(atY y: Double) -> Int {
        guard !pitches.isEmpty, rowHeight > 0, y.isFinite else { return 60 }
        return pitches[min(pitches.count - 1, max(0, Int(y / rowHeight)))]
    }
    /// `pitch` moved `rows` rows up (negative: down), staying on the rows shown. A pitch that is not
    /// shown moves from the nearest row.
    public func moved(_ pitch: Int, rows delta: Int) -> Int {
        guard !pitches.isEmpty else { return pitch }
        let index = row(of: pitch) ?? pitches.indices.min { abs(pitches[$0] - pitch) < abs(pitches[$1] - pitch) } ?? 0
        return pitches[min(pitches.count - 1, max(0, index - delta))]
    }
}

/// «Все / Лад / Используемые»: every key of two octaves, the key's scale (plus any note off it), or only
/// the pitches the part plays (Logic's collapse mode).
public enum PianoRollFold: String, CaseIterable, Sendable, Identifiable {
    case all, scale, inUse
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .all: AccessCopy.text("All")
        case .scale: AccessCopy.text("Scale")
        case .inUse: AccessCopy.text("In use")
        }
    }
    /// Rows for the window `low...low+23`. Folded rows grow (up to 48 pt) so the roll keeps its height
    /// and every row is easier to hit; In use shows every used pitch of the part, whatever the window.
    public func rows(low: Int, notes: [NoteEvent], scale: Set<Int>, height: Double = 576) -> PianoRollRows {
        let window = max(0, min(104, low))...min(127, max(0, min(104, low)) + 23)
        let used = Set(notes.map(\.pitch))
        var pitches: [Int]
        switch self {
        case .all: return PianoRollRows(pitches: Array(window.reversed()), rowHeight: 24)
        case .scale: pitches = window.filter { scale.contains($0 % 12) || used.contains($0) }
        case .inUse: pitches = used.sorted()
            if pitches.isEmpty { pitches = window.filter { scale.contains($0 % 12) } }
        }
        if pitches.isEmpty { pitches = Array(window) }
        let rowHeight = min(48, max(24, (height / Double(pitches.count)).rounded(.down)))
        return PianoRollRows(pitches: pitches.reversed(), rowHeight: rowHeight)
    }
}

extension NoteGesturePreview {
    /// The note a move or resize would commit on folded rows: vertical travel counts rows, not semitones.
    public static func preview(_ original: NoteEvent, operation: Operation, patternLength: Int,
                               translationX: Double, translationY: Double, barWidth: Double,
                               step: Int, rows: PianoRollRows) -> NoteEvent {
        guard translationY.isFinite, rows.rowHeight > 0 else { return original }
        let grid = max(1, step)
        let moves = steps(translationX: translationX, barWidth: barWidth, step: grid, patternLength: patternLength)
        let rowDelta = Int(min(127, max(-127, translationY / rows.rowHeight)).rounded())
        if moves == 0 && (operation == .resize || rowDelta == 0) { return original }
        var temporary = Pattern(length: patternLength, notes: [original])
        switch operation {
        case .resize:
            NoteEditing.resize(original.id, in: &temporary, duration: original.duration + moves * grid, step: grid)
        case .move:
            let pitch = rowDelta == 0 ? original.pitch : rows.moved(original.pitch, rows: -rowDelta)
            NoteEditing.move(original.id, in: &temporary, tick: original.tick + moves * grid, pitch: pitch, step: grid)
        }
        return temporary.notes?.first ?? original
    }
}

// MARK: - Piano roll: buttons for the selected notes

public enum NoteOperation: String, CaseIterable, Sendable, Identifiable {
    case earlier, later, down, up, octaveDown, octaveUp, duplicate, delete
    public var id: String { rawValue }
    /// The button's name. Up and down move a semitone in All and a step of the key when folded.
    public func title(fold: PianoRollFold) -> String {
        switch self {
        case .earlier: AccessCopy.text("Earlier by a step")
        case .later: AccessCopy.text("Later by a step")
        case .down: AccessCopy.text(fold == .all ? "Down a semitone" : "Down a step of the key")
        case .up: AccessCopy.text(fold == .all ? "Up a semitone" : "Up a step of the key")
        case .octaveDown: AccessCopy.text("Down an octave")
        case .octaveUp: AccessCopy.text("Up an octave")
        case .duplicate: AccessCopy.text("Duplicate")
        case .delete: AccessCopy.text("Delete")
        }
    }
    public var symbol: String {
        switch self {
        case .earlier: "arrow.left"
        case .later: "arrow.right"
        case .down: "arrow.down"
        case .up: "arrow.up"
        case .octaveDown: "arrow.down.square"
        case .octaveUp: "arrow.up.square"
        case .duplicate: "plus.square.on.square"
        case .delete: "trash"
        }
    }

    /// Applies the operation to the selected notes as one edit and returns the selection afterwards
    /// (the copies after Duplicate, nothing after Delete). The group keeps its shape (`NoteSelection`).
    @discardableResult
    public func apply(to pattern: inout Pattern, ids: Set<UUID>, step: Int, fold: PianoRollFold, keyRoot: Int, minor: Bool) -> Set<UUID> {
        let chosen = (pattern.notes ?? []).filter { ids.contains($0.id) }
        guard !chosen.isEmpty else { return [] }
        let grid = max(1, step)
        switch self {
        case .earlier: NoteSelection.shift(&pattern, ids: ids, ticks: -grid, semitones: 0)
        case .later: NoteSelection.shift(&pattern, ids: ids, ticks: grid, semitones: 0)
        case .up, .down:
            let direction = self == .up ? 1 : -1
            if fold == .all { NoteSelection.shift(&pattern, ids: ids, ticks: 0, semitones: direction) }
            else { pattern.notes = NoteTools.scaleTranspose(pattern.notes ?? [], ids: ids, steps: direction, root: keyRoot, minor: minor) }
        case .octaveUp: NoteSelection.shift(&pattern, ids: ids, ticks: 0, semitones: 12)
        case .octaveDown: NoteSelection.shift(&pattern, ids: ids, ticks: 0, semitones: -12)
        case .duplicate:
            var copies: Set<UUID> = []
            for note in chosen.sorted(by: { $0.tick < $1.tick }) {
                let before = Set((pattern.notes ?? []).map(\.id))
                try? NoteEditing.duplicate(note.id, in: &pattern, step: grid)
                copies.formUnion(Set((pattern.notes ?? []).map(\.id)).subtracting(before))
            }
            return copies
        case .delete:
            NoteSelection.delete(&pattern, ids: ids)
            return []
        }
        return ids
    }
}

/// Paste lands right after the selected note (or where the copied note was, with nothing selected),
/// snapped inside the pattern. The roll draws the outline here before the paste writes it.
public enum NotePaste {
    public static func landing(_ copied: NoteEvent, after selected: NoteEvent?, patternLength: Int, step: Int) -> NoteEvent {
        var note = copied
        guard patternLength > 0 else { return note }
        note.duration = max(1, min(note.duration, patternLength))
        note.tick = NoteEditing.snapped(selected.map { $0.tick + $0.duration } ?? copied.tick, step: step, length: patternLength, duration: note.duration)
        return note
    }

    /// Writes the copy where `landing` says and returns its id.
    @discardableResult
    public static func paste(_ copied: NoteEvent, after selected: NoteEvent?, into pattern: inout Pattern, step: Int) throws -> UUID? {
        let target = landing(copied, after: selected, patternLength: pattern.length, step: step)
        let before = Set((pattern.notes ?? []).map(\.id))
        try NoteEditing.insert(target, into: &pattern, step: step)
        return (pattern.notes ?? []).first { !before.contains($0.id) }?.id
    }
}

// MARK: - Step sequencer: labelled modes

/// What a tap on a step changes: on/off, its velocity, its chance or its repeats.
public enum StepEditMode: String, CaseIterable, Sendable, Identifiable {
    case onOff, velocity, chance, repeats
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .onOff: AccessCopy.text("On/Off")
        case .velocity: AccessCopy.text("Velocity")
        case .chance: AccessCopy.text("Chance")
        case .repeats: AccessCopy.text("Repeats")
        }
    }
    /// Values a tap walks through on a lit step.
    public var presets: [Int] {
        switch self {
        case .onOff: []
        case .velocity: [40, 70, 100, 127]
        case .chance: [100, 75, 50, 25]
        case .repeats: [1, 2, 3, 4]
        }
    }
}

public enum StepEditing {
    public enum Change: Equatable, Sendable {
        case remove
        case write(velocity: Int, probability: Int?, ratchet: Int?)
    }

    /// The step's value in a mode: velocity 1…127, chance 1…100, repeats 1…4; nil = off.
    public static func value(_ hit: DrumEvent?, mode: StepEditMode) -> Int? {
        guard let hit else { return nil }
        switch mode {
        case .onOff, .velocity: return hit.velocity
        case .chance: return hit.probability ?? 100
        case .repeats: return hit.ratchet ?? 1
        }
    }

    private static func write(_ hit: DrumEvent?, defaultVelocity: Int, velocity: Int? = nil, chance: Int? = nil, repeats: Int? = nil) -> Change {
        let v = min(127, max(1, velocity ?? hit?.velocity ?? defaultVelocity))
        let c = chance ?? hit?.probability ?? 100
        let r = repeats ?? hit?.ratchet ?? 1
        return .write(velocity: v, probability: c >= 100 ? nil : min(99, max(1, c)), ratchet: r <= 1 ? nil : min(4, r))
    }

    /// A tap. On/Off toggles; in a value mode an unlit step lights with a useful value (editing a step's
    /// value always turns it on) and a lit step moves to the next preset.
    public static func tapped(_ hit: DrumEvent?, mode: StepEditMode, defaultVelocity: Int) -> Change {
        switch mode {
        case .onOff: return hit == nil ? write(nil, defaultVelocity: defaultVelocity) : .remove
        case .velocity:
            guard let hit else { return write(nil, defaultVelocity: defaultVelocity) }
            return write(hit, defaultVelocity: defaultVelocity, velocity: mode.presets.first { $0 > hit.velocity } ?? mode.presets[0])
        case .chance:
            guard let hit else { return write(nil, defaultVelocity: defaultVelocity, chance: 75) }
            let current = hit.probability ?? 100
            return write(hit, defaultVelocity: defaultVelocity, chance: mode.presets.first { $0 < current } ?? 100)
        case .repeats:
            guard let hit else { return write(nil, defaultVelocity: defaultVelocity, repeats: 2) }
            let current = hit.ratchet ?? 1
            return write(hit, defaultVelocity: defaultVelocity, repeats: current >= 4 ? 1 : current + 1)
        }
    }

    /// VoiceOver's swipe up (+1) or down (−1). Up on an unlit step lights it; down never removes a step
    /// in a value mode (On/Off: down turns it off). Nil = nothing changes.
    public static func adjusted(_ hit: DrumEvent?, mode: StepEditMode, by direction: Int, defaultVelocity: Int) -> Change? {
        let up = direction >= 0
        guard let hit else { return up ? tapped(nil, mode: mode, defaultVelocity: defaultVelocity) : nil }
        switch mode {
        case .onOff: return up ? nil : .remove
        case .velocity: return write(hit, defaultVelocity: defaultVelocity, velocity: hit.velocity + (up ? 10 : -10))
        case .chance:
            let ladder = [25, 50, 75, 100], current = hit.probability ?? 100
            let index = ladder.firstIndex { $0 >= current } ?? ladder.count - 1
            return write(hit, defaultVelocity: defaultVelocity, chance: ladder[min(ladder.count - 1, max(0, index + (up ? 1 : -1)))])
        case .repeats: return write(hit, defaultVelocity: defaultVelocity, repeats: min(4, max(1, (hit.ratchet ?? 1) + (up ? 1 : -1))))
        }
    }

    /// Writes a change to the step `pad` at `tick` (one hit per pad and tick).
    public static func apply(_ change: Change, pad: Int, tick: Int, in pattern: inout Pattern) {
        switch change {
        case .remove:
            pattern.drums.removeAll { $0.pad == pad && $0.tick == tick }
            DrumTakes.pruneEmpty(&pattern)
        case .write(let velocity, let probability, let ratchet):
            if let index = pattern.drums.firstIndex(where: { $0.pad == pad && $0.tick == tick }) {
                pattern.drums[index].velocity = velocity
                pattern.drums[index].probability = probability
                pattern.drums[index].ratchet = ratchet
            } else {
                var hit = DrumEvent(tick: tick, pad: pad, velocity: velocity)
                hit.probability = probability; hit.ratchet = ratchet
                pattern.drums.append(hit)
            }
        }
    }

    /// "On" / "Off" in On/Off; "On, velocity 100", "On, chance 75%", "On, 3 times" in the value modes.
    public static func spokenValue(_ hit: DrumEvent?, mode: StepEditMode) -> String {
        let on = NSLocalizedString("On", comment: "Step"), off = NSLocalizedString("Off", comment: "Step")
        guard let hit else { return off }
        switch mode {
        case .onOff: return on
        case .velocity: return AccessCopy.format("%@, velocity %lld", on, hit.velocity)
        case .chance: return AccessCopy.format("%@, chance %lld%%", on, hit.probability ?? 100)
        case .repeats: return (hit.ratchet ?? 1) <= 1 ? AccessCopy.format("%@, once", on) : AccessCopy.format("%@, %lld times", on, hit.ratchet ?? 1)
        }
    }

    /// The short text drawn on a lit step in a value mode: "100", "75%", "×3".
    public static func shortValue(_ hit: DrumEvent?, mode: StepEditMode) -> String? {
        guard let hit else { return nil }
        switch mode {
        case .onOff: return nil
        case .velocity: return String(hit.velocity)
        case .chance: return "\(hit.probability ?? 100)%"
        case .repeats: return "×\(hit.ratchet ?? 1)"
        }
    }
}

// MARK: - Durations and levels, spoken in full

extension StepDivision {
    /// "1/8 triplet" instead of "1/8T".
    public var fullName: String {
        switch self {
        case .eighthTriplet: AccessCopy.text("1/8 triplet")
        case .sixteenthTriplet: AccessCopy.text("1/16 triplet")
        default: title
        }
    }
}

extension NoteRepeat.Rate {
    public var title: String {
        switch self {
        case .eighth: "1/8"
        case .sixteenth: "1/16"
        case .thirtySecond: "1/32"
        case .eighthTriplet: "1/8T"
        case .sixteenthTriplet: "1/16T"
        }
    }
    public var fullName: String {
        switch self {
        case .eighthTriplet: AccessCopy.text("1/8 triplet")
        case .sixteenthTriplet: AccessCopy.text("1/16 triplet")
        default: title
        }
    }
}

public enum SpokenLevel {
    /// "−6.0 decibels".
    public static func decibels(_ value: Double) -> String { AccessCopy.format("%.1f decibels", value) }
    /// Pan −1…1 as the mixer shows it (L50…R50): "centre", "25 left", "40 right".
    public static func pan(_ value: Double) -> String {
        let amount = Int((abs(value) * 50).rounded())
        if amount == 0 { return AccessCopy.text("centre") }
        return AccessCopy.format(value < 0 ? "%lld left" : "%lld right", amount)
    }
}
