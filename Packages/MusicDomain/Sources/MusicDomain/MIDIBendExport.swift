import Foundation

// MARK: - 59 · Pitch bends in MIDI export (architect B2)
//
// Monophonic tracks with expression get channel pitch bend (RPN 0 range ±12 semitones);
// polyphonic tracks with expression get MPE: each note with expression on its own member channel
// (`noteChannels`) taken from the channels no track uses, with the same RPN range. Bends follow the
// bend points and the vibrato (sampled), are centred before each note and after it. Notes without
// expression produce nothing, so classic MIDI files stay byte-identical. Group F owns this file.

enum MIDIBendExport {
    /// The bend range set with RPN 0 on every channel that bends (semitones).
    static let rangeSemitones = 12
    /// Notes overlapping by at most this many ticks still count as one line (legato).
    static let legatoOverlap = 24

    /// The channel `MIDIExporter.sequence` gives each track (harmony 0, bass 1, drums 9, melodies 2…).
    static func trackChannels(_ project: Project) -> [Int] {
        var melody = 2
        return project.tracks.map { track in
            switch track.role {
            case .harmony: return 0
            case .drums: return 9
            case .bass: return 1
            case .melody: defer { melody += 1 }; return melody
            }
        }
    }

    /// Tracks whose notes overlap (beyond a legato touch): they need MPE.
    static func polyphonic(_ notes: [CompiledNote], track: Int) -> Bool {
        let own = notes.filter { $0.track == track }.sorted { $0.tick < $1.tick }
        var end: Int?
        for note in own {
            if let end, note.tick < end - legatoOverlap { return true }
            end = max(end ?? note.tick, note.tick + note.duration)
        }
        return false
    }

    /// The MPE member channel of each note with expression on a polyphonic track (index into
    /// `notes`); a note keeps its track's channel when no member channel is free.
    static func noteChannels(_ project: Project, notes: [CompiledNote]) -> [Int: Int] {
        let expressive = Set(notes.indices.filter { notes[$0].expression != nil && notes[$0].pad < 0 }.map { notes[$0].track })
        guard !expressive.isEmpty else { return [:] }
        let channels = trackChannels(project)
        let free = (0..<16).filter { !channels.contains($0) && $0 != 9 }
        guard !free.isEmpty else { return [:] }
        var result: [Int: Int] = [:]
        var busyUntil: [Int: Int] = [:]
        var next = 0
        for track in expressive.sorted() where polyphonic(notes, track: track) {
            for index in notes.indices.sorted(by: { notes[$0].tick < notes[$1].tick }) where notes[index].track == track && notes[index].expression != nil {
                let note = notes[index]
                var chosen: Int?
                for step in 0..<free.count {
                    let channel = free[(next + step) % free.count]
                    if (busyUntil[channel] ?? Int.min) <= note.tick { chosen = channel; next = (next + step + 1) % free.count; break }
                }
                guard let channel = chosen else { continue }
                busyUntil[channel] = note.tick + note.duration
                result[index] = channel
            }
        }
        return result
    }

    static func events(_ project: Project, notes: [CompiledNote], range: Range<Int>) -> [MIDIExtraEvent] {
        guard notes.contains(where: { $0.expression != nil && $0.pad < 0 }) else { return [] }
        let duration = range.count
        let channels = trackChannels(project)
        let members = noteChannels(project, notes: notes)
        let ticksPerSecond = project.bpm / 60 * Double(ppq)
        var events: [MIDIExtraEvent] = []
        var configured = Set<Int>()
        func setRange(track: Int, channel: Int?) {
            let key = channel ?? channels[track]
            guard !configured.contains(key) else { return }
            configured.insert(key)
            // RPN 0 (pitch bend sensitivity) = ±12 semitones, then the null RPN.
            for (number, value) in [(101, 0), (100, 0), (6, rangeSemitones), (38, 0), (101, 127), (100, 127)] {
                events.append(MIDIExtraEvent(tick: 0, track: track, priority: 0, status: 0xB0, data: [UInt8(number), UInt8(value)], channel: channel))
            }
        }
        // Notes in channel order, so a bend stops where the next note on its channel starts.
        let order = notes.indices.filter { notes[$0].pad < 0 && project.tracks.indices.contains(notes[$0].track) }
            .sorted { notes[$0].tick < notes[$1].tick }
        var lines: [Int: [Int]] = [:]
        for index in order { lines[members[index] ?? 100 + channels[notes[index].track], default: []].append(index) }
        for line in lines.values {
            for (position, index) in line.enumerated() {
                let note = notes[index]
                guard let expression = note.expression, !expression.isEmpty else { continue }
                let channel = members[index]
                setRange(track: note.track, channel: channel)
                let next = position + 1 < line.count ? notes[line[position + 1]] : nil
                let start = note.tick
                let end = min(duration, note.tick + note.duration, max(start + 1, next.map { $0.tick } ?? Int.max))
                var last: Int?
                for (tick, cents) in samples(expression, duration: end - start, ticksPerSecond: ticksPerSecond) {
                    let value = bendValue(cents)
                    if value == last { continue }
                    events.append(MIDIExtraEvent(tick: start + tick, track: note.track, priority: 1, status: 0xE0, data: [UInt8(value & 127), UInt8(value >> 7)], channel: channel))
                    last = value
                }
                // Back to the centre for the next note on the channel (which sets its own bend first
                // when it has one).
                let nextBends = next.map { $0.tick <= end && $0.expression != nil } ?? false
                if last != 8192, !nextBends {
                    events.append(MIDIExtraEvent(tick: end, track: note.track, priority: 1, status: 0xE0, data: [0, 64], channel: channel))
                }
            }
        }
        return events.sorted { ($0.track, $0.tick) < ($1.track, $1.tick) }
    }

    /// 14-bit bend for a pitch offset in cents within ±`rangeSemitones`.
    static func bendValue(_ cents: Double) -> Int {
        let value = 8192 + cents / Double(rangeSemitones * 100) * 8192
        return min(16_383, max(0, Int(value.rounded())))
    }

    /// (tick, cents) along a note: every bend point, steps of 30 ticks between them, and the vibrato
    /// at eight samples a cycle.
    static func samples(_ expression: NoteExpression, duration: Int, ticksPerSecond: Double) -> [(Int, Double)] {
        guard duration > 0, ticksPerSecond > 0 else { return [] }
        var ticks = Set<Int>([0])
        for point in expression.bend ?? [] where point.tick < duration { ticks.insert(point.tick) }
        if let bend = expression.bend, bend.count >= 2 {
            for (a, b) in zip(bend, bend.dropFirst()) where a.cents != b.cents {
                for tick in stride(from: a.tick, to: min(b.tick, duration), by: 30) { ticks.insert(tick) }
            }
        }
        if let vibrato = expression.vibrato {
            let step = max(10, Int((ticksPerSecond / (vibrato.rateHz * 8)).rounded()))
            for tick in stride(from: min(duration - 1, vibrato.delayTicks), to: duration, by: step) { ticks.insert(tick) }
        }
        return ticks.sorted().prefix(4_000).map { tick in (tick, expression.curve(atSeconds: Double(tick) / ticksPerSecond, bpm: ticksPerSecond * 60 / Double(ppq))) }
    }
}
