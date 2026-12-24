import Foundation

/// 57 · The song as a few lines of text for a Claude request: only what the task needs, only
/// the parts or bars in focus in detail. Never the project name or audio; lyrics only when the
/// musician allowed them.
public enum SongDigest {
    public enum Focus: Sendable, Equatable {
        case song
        /// Parts by index (0-based).
        case parts([Int])
        /// Song bars (0-based, inclusive).
        case bars(ClosedRange<Int>)
    }
    public struct Detail: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let harmony = Detail(rawValue: 1)
        public static let backing = Detail(rawValue: 2)
        public static let notes = Detail(rawValue: 4)
        public static let mix = Detail(rawValue: 8)
        public static let lyrics = Detail(rawValue: 16)
        public static let standard: Detail = [.harmony, .backing]
    }

    public static func text(_ project: Project, focus: Focus = .song, detail: Detail = .standard) -> String {
        var lines: [String] = []
        let roots = ClaudeBacking.roots
        var key = "Key: \(roots[project.keyRoot]) \(project.minor ? "minor" : "major") · Tempo \(Int(project.bpm.rounded())) BPM · \(project.length / barTicks) bars"
        if let scale = project.scale, let kind = ScaleCatalog.kind(scale.kind) {
            let names = project.scaleIntervals.map { roots[($0 + project.keyRoot) % 12] }.joined(separator: " ")
            key += " · Scale: \(roots[project.keyRoot]) \(kind.name) (\(scale.kind); notes \(names))"
            if let pitches = project.instrumentPitches { key += " · Handpan notes: " + pitches.map(pitchName).joined(separator: " ") }
        } else if let scale = project.scale, scale.kind == "custom" {
            let names = project.scaleIntervals.map { roots[($0 + project.keyRoot) % 12] }.joined(separator: " ")
            key += " · Scale: the player's own handpan, ding \(roots[project.keyRoot]) (notes \(names))"
            if let pitches = project.instrumentPitches { key += " · Handpan notes: " + pitches.map(pitchName).joined(separator: " ") }
        }
        lines.append(key)
        lines.append("Parts:")
        for (index, section) in project.sections.enumerated() {
            let first = section.start / barTicks + 1, last = (section.start + section.length) / barTicks
            let focused = isFocused(index: index, section: section, focus: focus)
            let backing = section.backing ?? SectionBacking()
            var line = "\(index + 1). \(section.name) — bars \(first)–\(last) (\(section.length / barTicks) bars)"
            if focused && detail.contains(.harmony) {
                let slots = BackingEditor.chordSlots(project, sectionID: section.id)
                line += slots.isEmpty ? "; no chords" : "; chords: " + slots.map { "\(ClaudeBacking.symbol($0.chord)) \($0.beats)" }.joined(separator: ", ")
            }
            if detail.contains(.backing) {
                line += "; rhythm \(backing.rhythm ?? "own"); bass \(backing.bass?.rawValue ?? "held"); texture \(backing.resolvedTexture.rawValue); energy \(backing.resolvedEnergy.rawValue)"
                if let transition = section.transition { line += "; ends with \(transition.summary.lowercased())" }
            }
            if !focused { line += " (not in focus)" }
            lines.append(line)
            if focused && detail.contains(.lyrics), let lyrics = section.lyrics?.trimmingCharacters(in: .whitespacesAndNewlines), !lyrics.isEmpty {
                lines.append("   Lyrics:\n" + lyrics.split(separator: "\n").prefix(32).enumerated().map { "   [\($0.offset + 1)] \($0.element)" }.joined(separator: "\n"))
            }
        }
        if detail.contains(.notes) {
            for (index, track) in project.tracks.enumerated() where track.role == .melody {
                let bars = melodyBars(project, track: index, focus: focus)
                guard !bars.isEmpty else { continue }
                lines.append("Melody track \"\(trackTitle(project, index: index))\":")
                lines += bars.map { "   bar \($0.bar): \($0.line)" }
            }
        }
        if detail.contains(.mix) {
            let tracks = project.tracks.enumerated().map { index, track in
                "\(trackTitle(project, index: index)) \(Int(track.gain.rounded())) dB pan \(String(format: "%.1f", track.pan))\(track.mute ? " muted" : "")\(track.solo ? " solo" : "")"
            }
            lines.append("Mix: master \(Int(project.master.rounded())) dB; " + tracks.joined(separator: "; "))
        }
        return lines.joined(separator: "\n")
    }

    static func isFocused(index: Int, section: Section, focus: Focus) -> Bool {
        switch focus {
        case .song: return true
        case .parts(let parts): return parts.contains(index)
        case .bars(let bars):
            let first = section.start / barTicks, last = (section.start + section.length) / barTicks - 1
            return first <= bars.upperBound && last >= bars.lowerBound
        }
    }

    /// A track's role name for requests ("chords", "drums", "bass", "melody 1"…), never a user-typed name.
    /// The track's id in requests and actions: chords, drums, bass, or melody N (N counts the
    /// melody tracks from 1, whatever other tracks come first).
    public static func trackLabel(_ project: Project, index: Int) -> String {
        guard project.tracks.indices.contains(index) else { return "melody" }
        switch project.tracks[index].role {
        case .harmony: return "chords"
        case .drums: return "drums"
        case .bass: return "bass"
        case .melody: return "melody \(project.tracks[..<index].filter { $0.role == .melody }.count + 1)"
        }
    }

    /// The id plus what the musician named the track ("melody 2 (Flute)"), so words like
    /// "the flute" reach the right track. Track names are instrument names, never the project's.
    public static func trackTitle(_ project: Project, index: Int) -> String {
        let label = trackLabel(project, index: index)
        guard project.tracks.indices.contains(index),
              let name = project.tracks[index].name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
              name.lowercased() != label else { return label }
        return "\(label) (\(String(name.prefix(24))))"
    }

    static func melodyBars(_ project: Project, track: Int, focus: Focus) -> [(bar: Int, line: String)] {
        let range: ClosedRange<Int>
        switch focus {
        case .song: range = 0...max(0, project.length / barTicks - 1)
        case .bars(let bars): range = bars
        case .parts(let parts):
            let bars = parts.compactMap { index -> ClosedRange<Int>? in
                guard project.sections.indices.contains(index) else { return nil }
                let section = project.sections[index]
                return (section.start / barTicks)...((section.start + section.length) / barTicks - 1)
            }
            guard let low = bars.map(\.lowerBound).min(), let high = bars.map(\.upperBound).max() else { return [] }
            range = low...high
        }
        let notes = Compiler.written(project).filter { $0.track == track }
        return range.prefix(32).compactMap { bar in
            let inBar = notes.filter { $0.tick >= bar * barTicks && $0.tick < (bar + 1) * barTicks }
                .map { NoteEvent(tick: $0.tick - bar * barTicks, duration: $0.duration, pitch: $0.pitch, velocity: $0.velocity) }
            return inBar.isEmpty ? nil : (bar + 1, NoteLine.format(inBar))
        }
    }

    public static func pitchName(_ pitch: Int) -> String {
        ClaudeBacking.roots[((pitch % 12) + 12) % 12] + String(pitch / 12 - 1)
    }
}

/// 57 · A compact way for Claude to write melodies: one bar per line of "pitch:beats" tokens,
/// e.g. "D4:1 F4:0.5 A4:0.5 r:1 G4:1". About a third of the tokens of notes as JSON.
public enum NoteLine {
    static let beat = barTicks / 4

    /// One bar of notes (ticks relative to the bar) as a line; gaps become rests.
    public static func format(_ notes: [NoteEvent]) -> String {
        var tokens: [String] = []
        var cursor = 0
        for note in notes.sorted(by: { $0.tick < $1.tick }) where note.tick >= cursor && note.tick < barTicks {
            if note.tick > cursor { tokens.append("r:" + beats(note.tick - cursor)) }
            let duration = min(note.duration, barTicks - note.tick)
            tokens.append(SongDigest.pitchName(note.pitch) + ":" + beats(duration))
            cursor = note.tick + duration
        }
        return tokens.joined(separator: " ")
    }

    static func beats(_ ticks: Int) -> String {
        let value = Double(ticks) / Double(beat)
        if abs(value * 3 - (value * 3).rounded()) < 0.01, abs(value * 4 - (value * 4).rounded()) > 0.01 {
            let thirds = Int((value * 3).rounded())
            return thirds == 1 ? "t" : "\(thirds)t"
        }
        let rounded = (value * 4).rounded() / 4
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%g", rounded)
    }

    /// The MIDI pitch of a name like "D4", "F#3", "Bb5".
    public static func pitch(_ text: String) -> Int? {
        let chars = Array(text.trimmingCharacters(in: .whitespaces))
        guard let first = chars.first, let base = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11][String(first).uppercased()] else { return nil }
        var index = 1, accidental = 0
        while index < chars.count, chars[index] == "#" || chars[index] == "b" || chars[index] == "♯" || chars[index] == "♭" {
            accidental += chars[index] == "#" || chars[index] == "♯" ? 1 : -1; index += 1
        }
        guard let octave = Int(String(chars[index...])), (-1...9).contains(octave) else { return nil }
        return (octave + 1) * 12 + base + accidental
    }

    /// Parses one bar line into notes starting at `barStart` (ticks). Over-long bars are cut, odd
    /// pitches clamped to 36–96, and (when `project` has a scale) notes snapped into it.
    public static func parse(_ line: String, barStart: Int, project: Project? = nil, snap: Bool = false) -> (notes: [NoteEvent], repairs: [String]) {
        var notes: [NoteEvent] = [], repairs: [String] = []
        var cursor = 0
        for token in line.split(whereSeparator: { $0 == " " || $0 == "," }) {
            let parts = token.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2, let length = duration(parts[1]) else { repairs.append(String(format: NSLocalizedString("A note \"%@\" was not understood and was skipped.", comment: "AI repair"), String(token))); continue }
            defer { cursor += length }
            guard parts[0].lowercased() != "r" else { continue }
            guard cursor < barTicks else { repairs.append(NSLocalizedString("Notes past the end of a bar were cut.", comment: "AI repair")); break }
            guard var midi = pitch(parts[0]) else { repairs.append(String(format: NSLocalizedString("A note \"%@\" was not understood and was skipped.", comment: "AI repair"), String(token))); continue }
            if midi < 36 || midi > 96 { midi = min(96, max(36, midi)) }
            if snap, let project, !ScaleFit.contains(midi, in: project) || project.instrumentPitches != nil {
                let snapped = ScaleFit.snap(midi, in: project)
                if snapped != midi, !ScaleFit.contains(midi, in: project) { repairs.append(String(format: NSLocalizedString("%@ is outside the scale and became %@.", comment: "AI repair"), parts[0], SongDigest.pitchName(snapped))) }
                midi = snapped
            }
            let end = min(barTicks, cursor + length)
            notes.append(NoteEvent(tick: barStart + cursor, duration: max(30, end - cursor - 10), pitch: midi, velocity: 96))
        }
        return (notes, Array(NSOrderedSet(array: repairs)) as? [String] ?? repairs)
    }

    static func duration(_ text: String) -> Int? {
        let value = text.trimmingCharacters(in: .whitespaces)
        if value == "t" { return beat / 3 }
        if value.hasSuffix("t"), let count = Int(value.dropLast()), (1...12).contains(count) { return beat * count / 3 }
        guard let beats = Double(value), beats > 0, beats <= 4 else { return nil }
        return Int((beats * Double(beat)).rounded())
    }
}
