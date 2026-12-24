import Foundation

// MARK: - 84 · The lead line of a generated song
//
// The line written for a flute, a horn or a guitar was one half note after another from the first bar to the last, without a rest and
// without anything a listener could recognise. It is written part by part now: a motif of a bar or two, its answer, a rest to breathe at
// the end of every second or fourth bar, the motif again with another ending; the part that returns plays what it played. A calm part is
// sparse, a chorus fuller and higher, a solo dense. Long notes and notes on 1 and 3 belong to the chord; between them the line steps.

enum LeadWriter {
    /// How much a part's line plays.
    enum Density: Int { case sparse, normal, dense, solo }

    /// A bar in sixteenths: x a note, - it rings on, a dot a rest.
    private static let openings: [Density: [String]] = [
        .sparse: ["x-----x-x-------", "x-------....x---", "....x---x-------", "x-----------x---", "x---x-------....", "x-------x-----x-"],
        .normal: ["x-----x-x---x---", "x---x-x-x-------", "..x-x-x-x-------", "x-x-x---x-----x-", "....x-x-x---x-x-", "x-----x-x-x-x---"],
        .dense: ["x-x-x-x-x---x-x-", "x--x--x-x-x-x---", "..x-x-x-x-x-x-x-", "x---x-x-x-x-x-x-", "x-x---x-x-x-x---", "x--x--x---x-x-x-"],
        .solo: ["x-x-x-x-x-xxx-x-", "x-xxx-x-x-x-x-x-", "..x-x-xxx-x-x---", "x--x--x-xxx-x-x-", "x-x-xxx-x---x-x-", "xxx-x-x-x-xxx-x-"],
    ]
    /// A bar that ends a thought: at least a beat of it is silent.
    private static let endings: [Density: [String]] = [
        .sparse: ["x-----------....", "x-------........", "x-----x---......"],
        .normal: ["x-x-x-------....", "x---x-------....", "x-----x-----....", "x-------........"],
        .dense: ["x-x-x-x-----....", "x--x--x-----....", "x-x-x-------....", "x---x-x-x-......"],
        .solo: ["x-x-xxx-x---....", "xxx-x-x-x-......", "x-x-x-x-----....", "x--x--x-x-......"],
    ]

    /// How far the notes of a bar go from its first one, in steps of the scale.
    private static let shapes: [[Int]] = [
        [0, 1, 2, 4, 2, 1, 0, 1], [0, 2, 4, 3, 2, 1, 2, 0], [2, 1, 0, 2, 4, 3, 2, 1], [0, -1, 0, 2, 1, 0, -1, 0], [4, 3, 2, 1, 0, 1, 2, 3], [0, 2, 1, 3, 2, 4, 3, 5], [1, 0, 2, 0, 3, 2, 1, 0],
    ]

    private struct Bar { var steps: [(step: Int, length: Int)], shape: [Int], start: Int }

    /// The line of a melody track over bars of the song, ticks from the first of them.
    static func line(_ project: Project, track: Int, bars: ClosedRange<Int>, seed: UInt64) -> [NoteEvent] {
        let sounds = ladder(project, track: track)
        guard sounds.count >= 5 else { return [] }
        let chords = MelodyWriting.chords(project, bars: bars), first = bars.lowerBound * barTicks, end = (bars.upperBound + 1) * barTicks
        var result: [NoteEvent] = []
        for section in project.sections where section.start < end && section.start + section.length > first {
            let from = max(section.start, first), to = min(section.start + section.length, end)
            let letter = StyleForms.letter(section.name)
            let theme = Theme(density: density(section, letter: letter, project: project), lifted: letter == "c" || letter == "s", solo: letter == "s",
                              seed: seed ^ (UInt64(letter.unicodeScalars.first?.value ?? 118) &* 0x9e37_79b9_7f4a_7c15))
            var part: [NoteEvent] = [], last = theme.lifted ? sounds.count * 3 / 5 : sounds.count * 2 / 5
            let count = (to - from + barTicks - 1) / barTicks
            for number in 0..<count {
                let place = from - section.start + number * barTicks
                let bar = theme.bar(place / barTicks, last: place + barTicks >= section.length)
                part += notes(bar, at: from + number * barTicks - first, sounds: sounds, center: theme.lifted ? 0.6 : 0.42, chords: chords, last: &last)
            }
            result += part.filter { $0.tick < to - first }
        }
        return smoothed(result, sounds: sounds, chords: chords)
    }

    private static func density(_ section: Section, letter: String, project: Project) -> Density {
        let backing = section.backing ?? SectionBacking()
        if letter == "s" { return project.bpm > 132 ? .dense : .solo }
        switch backing.resolvedEnergy {
        case .calm: return .sparse
        case .normal: return backing.resolvedTexture == .pad && backing.bass != .walking ? .sparse : .normal
        case .dense: return project.bpm < 66 || project.bpm > 150 ? .normal : .dense
        }
    }

    /// The notes the line may play: the scale and the chords' own notes in the instrument's best octave and a half (a handpan its own).
    private static func ladder(_ project: Project, track: Int) -> [(pitch: Int, scale: Bool)] {
        if project.scale?.layout != nil, project.tracks[track].studioSound.map({ $0.hasPrefix("hang") || $0.contains("handpan") }) ?? true { return MelodyWriting.ladder(project).map { ($0, true) } }
        let entry = InstrumentCatalog.entry(project.tracks[track].studioSound)
        let whole = entry?.range ?? 48...96, best = (entry?.comfortable ?? whole).clamped(to: whole)
        // A cello and a trombone sing in their own octave, a flute and a violin above the chords.
        let low = min(max(best.lowerBound, best.lowerBound < 45 ? best.lowerBound + 12 : 60), max(whole.lowerBound, best.upperBound - 17)), high = min(best.upperBound, low + 17)
        guard low < high else { return whole.map { ($0, project.pitchClasses.contains($0 % 12)) } }
        return (low...high).map { ($0, project.pitchClasses.contains($0 % 12)) }
    }

    /// A part's motif, its answers and how they follow each other.
    private struct Theme {
        var density: Density, lifted: Bool, solo: Bool
        private var opening: Bar, second: Bar, answer: Bar, close: Bar, turn: Bar, pickup: Bool, paired: Bool
        private var seed: UInt64

        init(density: Density, lifted: Bool, solo: Bool, seed: UInt64) {
            var dice = SeededRandom(seed: seed)
            func pick(_ bars: [String]?, start: Int) -> Bar { LeadWriter.read(bars ?? [], shape: LeadWriter.shapes, start: start, dice: &dice) }
            self.density = density; self.lifted = lifted; self.solo = solo; self.seed = seed
            opening = pick(openings[density], start: 0)
            second = pick(openings[density], start: 1)
            answer = pick(endings[density], start: 1)
            close = pick(endings[density], start: 0)
            turn = pick(endings[density], start: 2)
            pickup = dice.chance(0.5)
            paired = dice.chance(0.6)
        }

        /// The bar at a place in its part: motif, answer, motif, ending; a solo goes on to new ideas every four bars.
        func bar(_ place: Int, last: Bool) -> Bar {
            var theme = self
            if solo, place >= 4 { theme = Theme(density: density, lifted: lifted, solo: false, seed: seed &+ UInt64(place / 4)) }
            if last { return theme.close }
            var bar: Bar
            switch place % 8 {
            case 0, 2, 4: bar = theme.opening
            case 6: bar = theme.opening; bar.start += 1
            case 1, 5: bar = theme.paired ? theme.answer : theme.second
            case 3: bar = theme.turn
            default: bar = theme.close
            }
            if theme.pickup, place % 4 == 3, let end = bar.steps.last, end.step + end.length <= 10 { bar.steps.append((14, 2)) }
            return bar
        }
    }

    private static func read(_ bars: [String], shape shapes: [[Int]], start: Int, dice: inout SeededRandom) -> Bar {
        guard let marks = bars.randomElement(using: &dice).map(Array.init), let shape = shapes.randomElement(using: &dice) else { return Bar(steps: [], shape: [0], start: 0) }
        let steps = marks.indices.filter { marks[$0] == "x" }.map { step -> (step: Int, length: Int) in
            (step, (marks[(step + 1)...].firstIndex { $0 != "-" } ?? 16) - step)
        }
        return Bar(steps: steps, shape: shape, start: start)
    }

    private static func tones(_ chords: [ChordEvent], at tick: Int) -> Set<Int> {
        let chord = chords.last { $0.tick <= tick && tick < $0.tick + $0.duration } ?? chords.first
        return Set((chord?.chord.notes ?? []).map { (($0 % 12) + 12) % 12 })
    }

    private static func notes(_ bar: Bar, at start: Int, sounds: [(pitch: Int, scale: Bool)], center: Double, chords: [ChordEvent], last: inout Int) -> [NoteEvent] {
        let scale = sounds.indices.filter { sounds[$0].scale }
        guard !scale.isEmpty else { return [] }
        // The bar begins near the middle of the line's range, not far from where the last one ended.
        let middle = Double(scale.count - 1) * center + Double(bar.start)
        let near = Double(scale.firstIndex { $0 >= last } ?? scale.count - 1)
        let base = Int((middle * 0.75 + near * 0.25).rounded())
        var result: [NoteEvent] = [], before: Int?
        for (index, item) in bar.steps.enumerated() {
            let tick = start + item.step * barTicks / 16
            let place = min(scale.count - 1, max(0, base + bar.shape[index % bar.shape.count]))
            let tones = tones(chords, at: tick), wanted = scale[place]
            // Long notes and the ones on 1 and 3 are the chord's; a note three times in a row moves on.
            let held = item.step % 8 == 0 || item.length >= 4
            var chosen = wanted
            if held || !sounds[wanted].scale {
                let own = sounds.indices.filter { tones.contains(sounds[$0].pitch % 12) }
                chosen = own.min { abs($0 - wanted) * 2 + ($0 == before ? 3 : 0) < abs($1 - wanted) * 2 + ($1 == before ? 3 : 0) } ?? wanted
            }
            // A chord that changes under a note it does not hold ends the note.
            var length = item.length * barTicks / 16
            if let change = chords.first(where: { $0.tick > tick && $0.tick < tick + length && !Self.tones(chords, at: $0.tick).contains(sounds[chosen].pitch % 12) }) { length = change.tick - tick }
            let velocity = (item.step == 0 ? 98 : item.step % 4 == 0 ? 92 : item.step % 2 == 0 ? 84 : 78) + min(6, max(-6, (chosen - sounds.count / 2) / 2))
            result.append(NoteEvent(tick: tick, duration: max(1, length), pitch: sounds[chosen].pitch, velocity: velocity))
            before = chosen
        }
        last = before ?? last
        return result
    }

    /// A short note between the chord's own steps to the next one; one that would leap plays the nearest note of its chord instead.
    private static func smoothed(_ notes: [NoteEvent], sounds: [(pitch: Int, scale: Bool)], chords: [ChordEvent]) -> [NoteEvent] {
        var notes = notes
        for index in notes.indices {
            let tones = tones(chords, at: notes[index].tick), pitch = notes[index].pitch
            guard !tones.isEmpty, !tones.contains(pitch % 12) else { continue }
            let next = index + 1 < notes.count && notes[index + 1].tick - notes[index].tick <= barTicks / 4 ? abs(notes[index + 1].pitch - pitch) : 9
            if (1...2).contains(next) { continue }
            if let own = sounds.map(\.pitch).filter({ tones.contains($0 % 12) }).min(by: { abs($0 - pitch) < abs($1 - pitch) }) { notes[index].pitch = own }
        }
        return notes
    }

    /// A number of the song's own content: the same song gets the same line, another variation of it another one.
    static func seed(_ project: Project, place: Int) -> UInt64 {
        var value: UInt64 = 0xcbf2_9ce4_8422_2325
        func add(_ number: Int) { value = (value ^ UInt64(bitPattern: Int64(number))) &* 0x0000_0100_0000_01b3 }
        for number in [project.keyRoot, project.minor ? 1 : 0, Int(project.bpm.rounded()), place] { add(number) }
        for section in project.sections { add(section.length / barTicks); add(Int(section.backing?.variety ?? 0)) }
        for pattern in project.patterns { for chord in pattern.chords.prefix(8) { add(chord.chord.root); add(chord.duration) } }
        return value ^ (value >> 31)
    }
}
