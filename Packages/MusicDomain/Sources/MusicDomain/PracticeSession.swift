import Foundation

// MARK: - 61 · Karaoke and practice (BUILD61_ARCHITECT §A1.8, BUILD61_DESIGN §1.8–§1.9; group P owns this file)
//
// Both run through the studio transport. The speed and the transpose are the render front's (`GrillaFront.h`):
// the whole mix is stretched, so MIDI parts follow the speed and audio keeps its pitch. Everything here is runtime
// state: the overlay below is applied to a copy of the song in `Session.sync()` (beside the drum-take playback)
// before `audio.submit`, and is never in the project, its history, Undo or an export. The one thing that is written
// to the song is the karaoke alignment's muted "Vocals as notes" track, as one edit with one Undo.

/// Karaoke's "Vocals: Off · Quiet · As is" and practice's "I'm playing: Off · Quiet" as runtime gains, and the loop
/// practice plays.
public struct PracticeOverlay: Equatable, Sendable {
    /// "Quiet": 15 dB down, so a guide is still heard (design §1.8, §1.9).
    public static let quietDB = -15.0

    /// Audio tracks (stems) and MIDI tracks to change: nil = muted, a number = dB added to the track's gain.
    public var audioTracks: [UUID: Double?] = [:]
    public var tracks: [UUID: Double?] = [:]
    /// The loop practice plays (ticks); nil = the studio's own loop. `Session.sync()` submits it in place of
    /// `loopRange` (looping) while the overlay is set.
    public var loop: Range<Int>?
    public init(audioTracks: [UUID: Double?] = [:], tracks: [UUID: Double?] = [:], loop: Range<Int>? = nil) {
        self.audioTracks = audioTracks; self.tracks = tracks; self.loop = loop
    }

    public var isEmpty: Bool { audioTracks.isEmpty && tracks.isEmpty && loop == nil }

    /// The song as it plays during practice (runtime only).
    public func applied(to project: Project) -> Project {
        guard !audioTracks.isEmpty || !tracks.isEmpty else { return project }
        var copy = project
        for index in copy.tracks.indices {
            guard let change = tracks[copy.tracks[index].id] else { continue }
            if let decibels = change { copy.tracks[index].gain = max(-61, min(6, copy.tracks[index].gain + decibels)) } else { copy.tracks[index].mute = true }
        }
        for index in (copy.audioTracks ?? []).indices {
            guard let change = audioTracks[copy.audioTracks![index].id] else { continue }
            if let decibels = change { copy.audioTracks![index].gain = max(-61, min(6, copy.audioTracks![index].gain + decibels)) } else { copy.audioTracks![index].mute = true }
        }
        return copy
    }

    /// The overlay of a practice or karaoke screen: the part "I'm playing" at `level`, karaoke's vocals, the loop.
    public static func make(_ project: Project, mine: PracticePart?, level: PracticeLevel, vocals: KaraokeVocals = .asIs,
                            loop: Range<Int>? = nil) -> PracticeOverlay {
        var overlay = PracticeOverlay(loop: loop.flatMap { PracticeLoop.clamped($0, in: project) })
        if let mine {
            let change: Double? = level == .off ? nil : quietDB
            switch mine {
            case .stem(let kind): for lane in project.stemLanes(kind) { overlay.audioTracks[lane.id] = change }
            case .track(let id): if project.tracks.contains(where: { $0.id == id }) { overlay.tracks[id] = change }
            }
        }
        if vocals != .asIs {
            let change: Double? = vocals == .off ? nil : quietDB
            for lane in KaraokeLyrics.vocalLanes(project) where overlay.audioTracks[lane.id] == nil { overlay.audioTracks[lane.id] = change }
            if KaraokeLyrics.vocalLanes(project).isEmpty, let melody = KaraokeLyrics.timingTrack(project), overlay.tracks[melody.id] == nil, !melody.mute {
                overlay.tracks[melody.id] = change
            }
        }
        return overlay
    }
}

/// "I'm playing": a stem (every lane of that kind) or, in a La Grilla song without stems, one MIDI track.
public enum PracticePart: Hashable, Sendable {
    case stem(StemKind)
    case track(UUID)
}

/// "Off · Quiet" (`practice.mine-level.0…1`).
public enum PracticeLevel: Int, CaseIterable, Sendable { case off = 0, quiet = 1 }

/// Karaoke's "Vocals: Off · Quiet · As is" (`karaoke.voice.0…2`).
public enum KaraokeVocals: Int, CaseIterable, Sendable { case off = 0, quiet = 1, asIs = 2 }

/// What practice plays (design §1.9 "Source").
public enum PracticeSource: Equatable, Sendable {
    /// A song with stem lanes (their kinds in lane order): the studio transport, "I'm playing" by stem.
    case stems([StemKind])
    /// A La Grilla song without stems: the studio transport, "I'm playing" by MIDI track.
    case song
    /// A file practised without separating (the I42 player); "I'm playing" needs stems.
    case file

    public static func of(_ project: Project) -> PracticeSource {
        let kinds = project.stemKinds
        return kinds.isEmpty ? .song : .stems(kinds)
    }

    /// The parts "I'm playing" offers, in order.
    public func parts(_ project: Project) -> [PracticePart] {
        switch self {
        case .stems(let kinds): kinds.map { PracticePart.stem($0) }
        case .song: project.tracks.filter { !$0.clips.isEmpty }.map { PracticePart.track($0.id) }
        case .file: []
        }
    }
}

extension Project {
    /// 61 · The audio tracks that play a stem of `kind`.
    public func stemLanes(_ kind: StemKind) -> [AudioTrack] { (audioTracks ?? []).filter { $0.stem?.kind == kind } }

    /// 61 · The stem kinds the song's lanes play, in the stems panel's order (vocals, drums, bass, other, backing).
    public var stemKinds: [StemKind] {
        let present = Set((audioTracks ?? []).compactMap { $0.stem?.kind })
        return (StemKind.laneOrder + [.backing]).filter(present.contains)
    }
}

// MARK: - Loop

/// The practice loop (design §1.9 "Overview"): handles that stick to bars, the chips "This part", "4 bars", "8 bars",
/// "Whole song", a bar earlier or later, and the label "Loop 1:12–1:28 · 8 bars".
public enum PracticeLoop {
    /// At least one bar, inside the song.
    public static func clamped(_ loop: Range<Int>, in project: Project) -> Range<Int>? {
        let length = project.length
        guard length >= barTicks else { return nil }
        let start = max(0, min(loop.lowerBound, length - barTicks))
        let end = max(start + 1, min(loop.upperBound, length))
        return start..<end
    }

    /// The bar line nearest to `tick` (inside the song).
    public static func snap(_ tick: Int, in project: Project) -> Int {
        let bars = Int((Double(tick) / Double(barTicks)).rounded())
        return max(0, min(project.length, bars * barTicks))
    }

    /// The part (section) playing at `tick`.
    public static func part(at tick: Int, in project: Project) -> Range<Int> {
        let section = project.sections.first { $0.start <= tick && tick < $0.start + $0.length } ?? project.sections.last ?? Section(name: "", length: barTicks)
        return section.start..<(section.start + section.length)
    }

    /// `bars` bars from the bar that holds `tick`, moved back so they end inside the song.
    public static func bars(_ bars: Int, from tick: Int, in project: Project) -> Range<Int> {
        let length = project.length, span = max(1, bars) * barTicks
        guard length > span else { return 0..<length }
        let start = max(0, min(tick / barTicks * barTicks, length - span))
        return start..<(start + span)
    }

    public static func whole(_ project: Project) -> Range<Int> { 0..<project.length }

    /// The loop a bar earlier (negative) or later, kept whole inside the song.
    public static func shifted(_ loop: Range<Int>, bars: Int, in project: Project) -> Range<Int> {
        let span = loop.count, length = project.length
        guard span < length else { return 0..<length }
        let start = max(0, min(loop.lowerBound + bars * barTicks, length - span))
        return start..<(start + span)
    }

    /// The loop with its start handle at `tick` (snapped to a bar, at least a bar before the end).
    public static func movingStart(_ loop: Range<Int>, to tick: Int, in project: Project) -> Range<Int> {
        let start = min(snap(tick, in: project), loop.upperBound - barTicks)
        return max(0, start)..<loop.upperBound
    }

    /// The loop with its end handle at `tick` (snapped to a bar, at least a bar after the start).
    public static func movingEnd(_ loop: Range<Int>, to tick: Int, in project: Project) -> Range<Int> {
        let end = max(snap(tick, in: project), loop.lowerBound + barTicks)
        return loop.lowerBound..<min(project.length, end)
    }

    /// Bars a loop spans (a part shorter than a bar counts one).
    public static func barCount(_ loop: Range<Int>) -> Int { max(1, Int((Double(loop.count) / Double(barTicks)).rounded(.up))) }

    /// The bar number (1-based) a tick is in.
    public static func bar(_ tick: Int) -> Int { max(0, tick) / barTicks + 1 }

    /// "1:12" for a song position.
    public static func time(_ tick: Int, bpm: Double) -> String {
        let seconds = max(0, Int(AudioTrackEditing.seconds(ticks: tick, bpm: max(1, bpm)).rounded(.down)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    /// The values of the label "Loop %@–%@ · %@ bars".
    public static func label(_ loop: Range<Int>, bpm: Double) -> (start: String, end: String, bars: String) {
        (time(loop.lowerBound, bpm: bpm), time(loop.upperBound, bpm: bpm), String(barCount(loop)))
    }
}

// MARK: - Speed and the front

/// The speed and key of practice (design §1.9 "Speed", "Key"), and what the render front is told.
public enum PracticeSpeed {
    public static let slowest = 0.5
    public static let step = 0.05
    /// The chips "50" "70" "85" "100" (`practice.speed.<n>`).
    public static let chips = [50, 70, 85, 100]
    public static let semitones = -6...6
    /// Karaoke's "Shift for your voice" (`karaoke.key`).
    public static let karaokeSemitones = -2...2

    /// A rate on the slider's 5 % steps between 50 % and 100 %.
    public static func clamped(_ rate: Double) -> Double {
        guard rate.isFinite else { return 1 }
        // Whole percent steps (14 × 5 / 100 is exactly 0.7; 14 × 0.05 is not).
        return min(1, max(slowest, (rate / step).rounded() * 5 / 100))
    }

    public static func percent(_ rate: Double) -> Int { Int((clamped(rate) * 100).rounded()) }

    /// "Speed up on its own" (second tier): +5 % every 2 loops, up to 100 %.
    public static func ramped(from rate: Double, passes: Int) -> Double { clamped(rate + Double(max(0, passes) / 2) * step) }

    /// The cheaper stretch on A13 (iPhone 11 family and SE 2, `iPhone12,x`); the simulator and unknown models take
    /// the default.
    public static func cheaper(modelIdentifier: String) -> Bool {
        guard modelIdentifier.hasPrefix("iPhone") else { return false }
        return Int(modelIdentifier.dropFirst("iPhone".count).prefix { $0.isNumber }) == 12
    }
}

/// What the render front plays (`lg_render_front_practice` and `lg_render_front_transport`).
public struct PracticeFrontSettings: Equatable, Sendable {
    public var rate = 1.0
    public var semitones = 0
    public var click = false
    public var countIn = false
    public var cheaper = false
    public init(rate: Double = 1, semitones: Int = 0, click: Bool = false, countIn: Bool = false, cheaper: Bool = false) {
        self.rate = PracticeSpeed.clamped(rate); self.semitones = max(-6, min(6, semitones)); self.click = click; self.countIn = countIn; self.cheaper = cheaper
    }
    /// The front stretches (otherwise the kernel's output passes straight through).
    public var stretches: Bool { rate < 0.9995 || semitones != 0 }
    /// Nothing for the front to do.
    public var isOff: Bool { !stretches && !click && !countIn }
}

// MARK: - Karaoke lyrics

/// A syllable of a timed line: its note's start and end (ticks), its text and where it sits in the line's text.
public struct KaraokeSyllable: Equatable, Sendable {
    public var tick: Int
    public var end: Int
    public var text: String
    /// Character offsets in the line's text (nil when the syllable could not be found in it).
    public var characters: Range<Int>?
    /// The note was unsure (low confidence).
    public var unsure: Bool
}

/// A line of the song's lyrics on the karaoke screen.
public struct KaraokeLine: Equatable, Sendable, Identifiable {
    public var id: Int
    public var section: String
    public var text: String
    public var start: Int
    public var end: Int
    /// Empty while the lyrics are not timed.
    public var syllables: [KaraokeSyllable]
    /// Some syllables found no note or sat on unsure notes: "check the marked lines".
    public var unsure: Bool
}

/// The karaoke screen's lyrics (design §1.8): each part's lines, timed by the syllables under the sung notes of the
/// timing track (the alignment's "Vocals as notes", or a melody with words under it), else spread over the part.
public enum KaraokeLyrics {
    public enum State: Equatable, Sendable { case empty, untimed, timed }

    /// The names the alignment's track may carry (EN and RU of the Stems key "Vocals as notes").
    public static let trackNames: Set<String> = ["Vocals as notes", "Голос нотами"]

    /// The lanes karaoke's "Vocals" changes: the vocal stem lanes, else build-60 vocal tracks.
    public static func vocalLanes(_ project: Project) -> [AudioTrack] {
        let stems = project.stemLanes(.vocals)
        return stems.isEmpty ? (project.audioTracks ?? []).filter { $0.kind == .vocal } : stems
    }

    /// The melody track whose notes carry the most syllables (ties: the alignment's track).
    public static func timingTrack(_ project: Project) -> Track? {
        var best: (track: Track, count: Int, named: Bool)?
        for track in project.tracks where track.role == .melody {
            let count = notes(project, track: track).filter { $0.note.syllable.map { !$0.isEmpty && $0 != LyricAligner.melisma } ?? false }.count
            guard count > 0 else { continue }
            let named = trackNames.contains(track.name ?? "")
            if best == nil || count > best!.count || (count == best!.count && named && !best!.named) { best = (track, count, named) }
        }
        return best?.track
    }

    /// A melody track's notes at their song ticks, in order (clips loop their pattern like the compiler).
    public static func notes(_ project: Project, track: Track) -> [(tick: Int, note: NoteEvent)] {
        var result: [(tick: Int, note: NoteEvent)] = []
        for clip in track.clips where clip.muted != true {
            guard let pattern = project.patterns.first(where: { $0.id == clip.patternID }), pattern.length > 0 else { continue }
            for cycle in stride(from: -clip.offset, to: clip.length, by: pattern.length) {
                for note in pattern.notes ?? [] {
                    let local = cycle + note.tick
                    if local >= 0 && local < clip.length { result.append((clip.start + local, note)) }
                }
            }
        }
        return result.sorted { $0.tick < $1.tick }
    }

    /// Every line of the song's lyrics, part by part, timed when the timing track has syllables in that part.
    public static func lines(_ project: Project) -> [KaraokeLine] {
        let timing = timingTrack(project).map { notes(project, track: $0) } ?? []
        var result: [KaraokeLine] = []
        for section in project.sections {
            let texts = (section.lyrics ?? "").components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard !texts.isEmpty else { continue }
            let end = section.start + section.length
            let sung = timing.filter { $0.tick >= section.start && $0.tick < end }
            var lines = timed(texts, sung: sung, section: section)
            if lines == nil {
                // Untimed: the lines share the part evenly, bar by bar (like the teleprompter).
                let bars = max(1, section.length / barTicks)
                lines = texts.indices.map { index in
                    let start = section.start + (bars * index / texts.count) * barTicks
                    return KaraokeLine(id: 0, section: section.name, text: texts[index], start: start, end: start, syllables: [], unsure: false)
                }
            }
            for var line in lines ?? [] {
                line.id = result.count
                result.append(line)
            }
        }
        for index in result.indices {
            let next = index + 1 < result.count ? result[index + 1].start : (project.sections.last.map { $0.start + $0.length } ?? result[index].start)
            result[index].end = max(result[index].start, next)
        }
        return result
    }

    /// The lines of a part timed by its sung syllables (nil when they do not cover every line).
    static func timed(_ texts: [String], sung: [(tick: Int, note: NoteEvent)], section: Section) -> [KaraokeLine]? {
        let placed = sung.filter { $0.note.syllable.map { !$0.isEmpty && $0 != LyricAligner.melisma } ?? false }
        guard !placed.isEmpty else { return nil }
        var lines: [KaraokeLine] = []
        var cursor = 0
        for text in texts {
            let expected = Syllables.line(text).count
            var syllables: [KaraokeSyllable] = []
            var counted = 0
            var search = 0
            while cursor < placed.count, counted < max(1, expected) {
                let item = placed[cursor]
                let raw = item.note.syllable ?? ""
                let words = 1 + raw.filter { $0 == " " }.count
                let range = locate(raw, in: text, from: search)
                if let range { search = range.upperBound }
                syllables.append(KaraokeSyllable(tick: item.tick, end: item.tick + max(1, item.note.duration), text: raw, characters: range,
                                                 unsure: (item.note.confidence ?? 1) < TranscribedNote.uncertainBelow))
                counted += words
                cursor += 1
            }
            guard let first = syllables.first else { return nil }
            lines.append(KaraokeLine(id: 0, section: section.name, text: text, start: first.tick, end: first.tick, syllables: syllables,
                                     unsure: counted < expected || syllables.contains(where: \.unsure)))
        }
        return lines
    }

    /// Where a syllable ("лю-", "бовь", "the sun" after "Fit") sits in a line's text, from character `from` on.
    static func locate(_ syllable: String, in text: String, from: Int) -> Range<Int>? {
        let core = syllable.hasSuffix("-") ? String(syllable.dropLast()) : syllable
        guard !core.isEmpty else { return nil }
        let characters = Array(text.lowercased()), needle = Array(core.lowercased())
        guard needle.count <= characters.count else { return nil }
        var start = max(0, from)
        while start + needle.count <= characters.count {
            if Array(characters[start..<(start + needle.count)]) == needle { return start..<(start + needle.count) }
            start += 1
        }
        return nil
    }

    public static func state(_ lines: [KaraokeLine]) -> State {
        if lines.isEmpty { return .empty }
        return lines.contains { !$0.syllables.isEmpty } ? .timed : .untimed
    }

    /// The line sung at `tick` (the last that started; nil before the first).
    public static func current(_ lines: [KaraokeLine], at tick: Double) -> Int? {
        var found: Int?
        for line in lines where Double(line.start) <= tick { found = line.id }
        return found
    }

    /// The syllable of `line` sung at `tick` (the last that started, while its note or the next has not begun).
    public static func syllable(_ line: KaraokeLine, at tick: Double) -> Int? {
        var found: Int?
        for (index, syllable) in line.syllables.enumerated() where Double(syllable.tick) <= tick { found = index }
        return found
    }
}

// MARK: - Karaoke alignment

/// Lyrics fitted to the vocal stem (design §1.8 "Fit", architect §A1.8): the 59 melody analysis of the vocal stem
/// (`VoiceTakeAnalyzer`, pYIN, no speech recognition) and build 60's words under notes (`LyricAligner`) lay each
/// part's syllables on the sung notes. The notes become a muted melody track "Vocals as notes" (syllables editable in
/// the Piano Roll); one edit adds it and one Undo removes it with the timing.
public enum KaraokeAlignment {
    public struct Report: Equatable, Sendable {
        /// Syllables placed on a note, and all the syllables of the lyrics.
        public var fitted: Int
        public var total: Int
        public var trackID: UUID
    }

    public enum Failure: Error, Equatable, Sendable {
        case noLyrics, noVocalStem, noVoice, tooManyTracks
    }

    /// Velocity of the notes (the track is muted; it shows in the Piano Roll).
    static let velocity = 90

    /// The vocal stem's take and the song second its take second 0 sits at (the lane's first clip).
    public static func vocalTake(_ project: Project) -> (lane: AudioTrack, assetID: UUID, origin: Double)? {
        guard let lane = project.stemLanes(.vocals).first, let clip = lane.clips.min(by: { $0.start < $1.start }) else { return nil }
        return (lane, clip.assetID, AudioTrackEditing.seconds(ticks: clip.start, bpm: project.bpm) - clip.offset)
    }

    /// The alignment's earlier track, if any.
    public static func existingTrack(_ project: Project) -> Track? {
        project.tracks.first { $0.role == .melody && $0.mute && KaraokeLyrics.trackNames.contains($0.name ?? "") }
    }

    /// Lays the lyrics on `notes` (the vocal take's sung notes, take seconds; `frames` its analysis for the onset
    /// evidence) and writes the muted track `name` (replacing an earlier alignment). `origin`: the song second of take
    /// second 0.
    @discardableResult
    public static func apply(notes: [SungNote], frames: VoiceTakeFrames?, origin: Double, name: String, to project: inout Project) throws -> Report {
        let lyricSections = project.sections.filter { !($0.lyrics ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !lyricSections.isEmpty else { throw Failure.noLyrics }
        guard !notes.isEmpty else { throw Failure.noVoice }
        var working = project
        if let old = existingTrack(working) { try working.deleteTrack(old.id) }
        guard working.tracks.count < 8 else { throw Failure.tooManyTracks }
        let bpm = working.bpm
        // Song ticks of every sung note, in order.
        let placed = notes.sorted { $0.onset < $1.onset }.map { note -> (tick: Int, duration: Int, note: SungNote) in
            let tick = AudioTrackEditing.ticks(seconds: origin + note.onset, bpm: bpm)
            return (tick, max(30, AudioTrackEditing.ticks(seconds: note.duration, bpm: bpm)), note)
        }
        var track = Track(role: .melody)
        track.name = String(name.prefix(40))
        track.mute = true
        track.color = 3
        var fitted = 0, total = 0
        for section in working.sections {
            let end = section.start + section.length
            let inside = placed.filter { $0.tick >= section.start && $0.tick < end }
            guard !inside.isEmpty else { continue }
            var events = inside.map { item -> NoteEvent in
                let local = item.tick - section.start
                var event = NoteEvent(tick: local, duration: max(1, min(item.duration, section.length - local)), pitch: max(0, min(127, Int(item.note.pitch.rounded()))),
                                      velocity: velocity, confidence: item.note.confidence)
                event.syllable = nil
                return event
            }
            if let lyrics = section.lyrics, !lyrics.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let original = LyricAligner.syllables(lyrics)
                total += original.count
                let words = original.count > inside.count ? LyricAligner.fit(original, notes: inside.count) : original
                let evidence = LyricAligner.evidence(inside.map { (onset: $0.note.onset, duration: $0.note.duration) }, frames: frames)
                let result = LyricAligner.align(words, evidence: evidence)
                for index in events.indices {
                    guard let text = result.texts[index], text != LyricAligner.melisma else { continue }
                    events[index].syllable = String(text.prefix(32))
                }
                // A syllable "Fit" joined counts as the syllables it holds.
                for (index, word) in words.enumerated() where result.notes[index] != nil { fitted += max(1, Syllables.line(word.text.replacingOccurrences(of: "-", with: "")).count) }
            }
            let pattern = Pattern(length: section.length, notes: events)
            working.patterns.append(pattern)
            track.clips.append(Clip(patternID: pattern.id, start: section.start, length: section.length))
        }
        guard !track.clips.isEmpty else { throw Failure.noVoice }
        working.tracks.append(track)
        working.removeUnusedPatterns()
        try working.validate()
        project = working
        return Report(fitted: min(fitted, total), total: total, trackID: track.id)
    }

    /// UI-test notes (`--stems-fixture=vocals-lyrics`): one sung note per syllable, spread through each part with
    /// lyrics, as the vocal take would give them (take second 0 = song second 0).
    public static func fixtureNotes(_ project: Project) -> [SungNote] {
        var notes: [SungNote] = []
        for section in project.sections {
            let count = Syllables.count(section.lyrics ?? "")
            guard count > 0 else { continue }
            let span = Double(section.length) / Double(count)
            for index in 0..<count {
                let tick = Double(section.start) + span * Double(index)
                let onset = AudioTrackEditing.seconds(ticks: Int(tick.rounded()), bpm: project.bpm)
                let duration = AudioTrackEditing.seconds(ticks: Int((span * 0.8).rounded()), bpm: project.bpm)
                notes.append(SungNote(id: StableID.uuid("karaoke-fixture|\(section.id)|\(index)"), onset: onset, duration: duration,
                                      pitch: Double(60 + (index * 2) % 7), confidence: index % 9 == 8 ? 0.4 : 0.9))
            }
        }
        return notes
    }
}
