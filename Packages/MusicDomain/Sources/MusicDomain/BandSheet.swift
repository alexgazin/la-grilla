import Foundation

// MARK: - 57 · Band sheet

/// Who a note on the band sheet is for.
public enum BandRole: String, Codable, CaseIterable, Sendable {
    case keys, bass, drums, melody, band
    /// English; the app localizes it.
    public var title: String {
        switch self {
        case .keys: "Keys"
        case .bass: "Bass"
        case .drums: "Drums"
        case .melody: "Melody"
        case .band: "Band"
        }
    }
}

/// What the band reads: a header, the form, and each part as rows of four bars with chord
/// symbols, notes per role and the transition into the next part. Pure data: the app previews
/// it and draws the PDF from it.
public struct BandSheetLayout: Equatable, Sendable {
    public struct Header: Equatable, Sendable {
        public var title: String
        /// "D minor", "D Kurd".
        public var key: String
        public var tempo: Int
        /// "Intro 4 · Verse 8 · Chorus 8".
        public var form: String
    }
    public struct Bar: Equatable, Sendable {
        /// Song bar from 1.
        public var number: Int
        /// Chord symbols starting in the bar; "%" repeats the previous bar's chord; empty = no chord.
        public var chords: [String]
    }
    public struct Row: Equatable, Sendable { public var bars: [Bar] }
    public struct Note: Equatable, Sendable {
        public var role: BandRole
        public var text: String
    }
    public struct Part: Equatable, Sendable {
        /// 0-based.
        public var index: Int
        public var name: String
        public var firstBar: Int
        public var bars: Int
        public var rows: [Row]
        public var notes: [Note]
        /// "Into Chorus: Fill · Crash".
        public var transition: String?
        public var lyrics: [String]
    }
    public var header: Header
    public var parts: [Part]
}

public enum BandSheet {
    public static let barsPerRow = 4
    public static let maxNoteLength = 120

    /// The sheet for a song. `notes` (by 0-based part, then role) replace the generated notes.
    public static func make(_ project: Project, notes: [Int: [BandRole: String]]? = nil, includeNotes: Bool = true, includeLyrics: Bool = true) -> BandSheetLayout {
        let header = BandSheetLayout.Header(title: project.name, key: project.scaleName, tempo: Int(project.bpm.rounded()), form: form(project))
        let parts = project.sections.enumerated().map { index, section -> BandSheetLayout.Part in
            let bars = barChords(project, section: section)
            let first = section.start / barTicks + 1
            let rows = stride(from: 0, to: bars.count, by: barsPerRow).map { start in
                BandSheetLayout.Row(bars: (start..<min(bars.count, start + barsPerRow)).map { BandSheetLayout.Bar(number: first + $0, chords: bars[$0]) })
            }
            var roleNotes: [BandSheetLayout.Note] = []
            if includeNotes {
                var merged = generatedNotes(project, part: index)
                for (role, text) in notes?[index] ?? [:] {
                    let clean = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxNoteLength))
                    merged[role] = clean.isEmpty ? nil : clean
                }
                roleNotes = BandRole.allCases.compactMap { role in merged[role].map { BandSheetLayout.Note(role: role, text: $0) } }
            }
            let lyrics = includeLyrics ? (section.lyrics ?? "").components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(16).map { String($0) } : []
            return BandSheetLayout.Part(index: index, name: section.name, firstBar: first, bars: section.length / barTicks, rows: rows, notes: roleNotes,
                                        transition: transition(project, part: index), lyrics: lyrics)
        }
        return BandSheetLayout(header: header, parts: parts)
    }

    /// "Intro 4 · Verse 8 · Chorus 8".
    public static func form(_ project: Project) -> String {
        project.sections.map { "\($0.name) \($0.length / barTicks)" }.joined(separator: " · ")
    }

    /// The chord symbols of each bar of a part, spelled in the part's key (flats in flat keys).
    public static func barChords(_ project: Project, section: Section) -> [[String]] {
        let events = Arrangement.harmony(project, section: section)
        let shift = section.transpose ?? 0
        let key = ((project.keyRoot + shift) % 12 + 12) % 12
        func spelled(_ chord: Chord) -> String {
            MusicalNotation.chordSymbol(transposed(chord, by: shift), keyRoot: key, minor: project.minor)
        }
        let count = max(1, section.length / barTicks)
        var result: [[String]] = []
        for bar in 0..<count {
            let start = bar * barTicks, end = start + barTicks
            let starting = events.filter { $0.tick >= start && $0.tick < end }
            if !starting.isEmpty {
                result.append(starting.prefix(4).map { spelled($0.chord) })
            } else if events.contains(where: { $0.tick < start && $0.tick + $0.duration > start }) {
                result.append(["%"])
            } else {
                result.append([])
            }
        }
        return result
    }

    /// The chord moved by `semitones` (spellings reset so the new key spells it).
    public static func transposed(_ chord: Chord, by semitones: Int) -> Chord {
        guard semitones % 12 != 0 else { return chord }
        var moved = chord
        moved.root = ((chord.root + semitones) % 12 + 12) % 12
        if let bass = chord.slashBass { moved.slashBass = ((bass + semitones) % 12 + 12) % 12 }
        moved.voicedNotes = chord.voicedNotes?.map { $0 + semitones }
        moved.rootBassPitch = nil
        return moved
    }

    /// Notes from the part's backing: texture for keys, bass style for bass, beat and energy for drums.
    public static func generatedNotes(_ project: Project, part index: Int) -> [BandRole: String] {
        guard project.sections.indices.contains(index) else { return [:] }
        let section = project.sections[index]
        let backing = section.backing ?? SectionBacking()
        var notes: [BandRole: String] = [:]
        let hasChords = !Arrangement.harmony(project, section: section).isEmpty
        if hasChords { notes[.keys] = NSLocalizedString(backing.resolvedTexture.title, comment: "Texture") }
        if hasChords, backing.bass != nil || project.tracks.contains(where: { $0.role == .bass }) {
            notes[.bass] = NSLocalizedString((backing.bass ?? .held).title, comment: "Bass style")
        }
        if let drums = project.tracks.firstIndex(where: { $0.role == .drums }) {
            let hits = !Arrangement.materialize(project, track: project.tracks[drums], section: section).drums.isEmpty
            if hits {
                let beat = backing.rhythm.flatMap(BeatPreset.preset).map { NSLocalizedString($0.title, comment: "Beat") } ?? NSLocalizedString("As programmed", comment: "Band sheet")
                switch backing.resolvedEnergy {
                case .calm: notes[.drums] = String(format: NSLocalizedString("%@ · calmer", comment: "Band sheet"), beat)
                case .dense: notes[.drums] = String(format: NSLocalizedString("%@ · fuller", comment: "Band sheet"), beat)
                case .normal: notes[.drums] = beat
                }
            } else {
                notes[.drums] = NSLocalizedString("Drums out", comment: "Band sheet")
            }
        }
        return notes
    }

    /// "Into Chorus: Fill · Crash", or the last part's ending.
    public static func transition(_ project: Project, part index: Int) -> String? {
        guard project.sections.indices.contains(index), let transition = project.sections[index].transition, !transition.isEmpty else { return nil }
        let words = transition.summary.components(separatedBy: " · ").map { NSLocalizedString($0, comment: "Transition") }.joined(separator: " · ")
        guard index + 1 < project.sections.count else { return words }
        return String(format: NSLocalizedString("Into %@: %@", comment: "Band sheet"), project.sections[index + 1].name, words)
    }
}

/// Claude's role notes for the band sheet.
public struct BandNotesPlan: Codable, Equatable, Sendable {
    public struct Note: Codable, Equatable, Sendable {
        public var part: Int
        public var role: String
        public var text: String
    }
    public var notes: [Note]
}

/// 57 · Short notes per part and role for the band sheet (optional; the sheet has notes from the
/// backing without it).
public enum BandNotesTask: ClaudeTask {
    public struct Input: Sendable {
        public var project: Project
        public var language: String
        public var styleMemory: String?
        public var variation: Int
        public init(project: Project, language: String, styleMemory: String? = nil, variation: Int = 0) {
            self.project = project; self.language = language; self.styleMemory = styleMemory; self.variation = variation
        }
    }
    public typealias Plan = BandNotesPlan
    /// Notes by 0-based part, then role.
    public typealias Output = [Int: [BandRole: String]]

    public static let profile = ClaudeTaskProfile(id: "band-notes", tier: .light, maxTokens: 3000, scopes: [.music])

    public static let instructions = """
    TASK: ROLE NOTES FOR A BAND SHEET
    Write short notes a live band reads on a chord chart: for each part, what keys, bass, drums and melody play, and \
    band-wide cues (stops, dynamics, who starts).
    - Follow the song's backing: its textures, bass styles, beats, energy and transitions.
    - Each note at most 12 words, concrete and playable ("Root–fifth, lock with the kick", "Ride on 2 and 4, build into the chorus").
    - part counts from 1. Use only the roles keys, bass, drums, melody, band; at most one note per role per part.
    """

    public static var schema: JSONValue {
        Schema.object(["notes": Schema.array(Schema.object([
            "part": Schema.int("Part number from 1"),
            "role": Schema.oneOf(BandRole.allCases.map(\.rawValue)),
            "text": Schema.string(),
        ]))])
    }

    public static func content(_ input: Input) throws -> [ClaudeContent] {
        var lines = [ClaudePipeline.header(task: "write role notes for a band sheet", language: input.language, variation: input.variation)]
        lines.append(SongDigest.text(input.project, focus: .song, detail: [.harmony, .backing]))
        if let memory = input.styleMemory, !memory.isEmpty { lines.append("Musician usually: " + String(memory.prefix(500))) }
        return [.text(lines.joined(separator: "\n"))]
    }

    public static func offlinePlan(_ input: Input) -> BandNotesPlan? {
        let notes = input.project.sections.indices.flatMap { index in
            BandSheet.generatedNotes(input.project, part: index).sorted { $0.key.rawValue < $1.key.rawValue }
                .map { BandNotesPlan.Note(part: index + 1, role: $0.key.rawValue, text: $0.value) }
        }
        return BandNotesPlan(notes: notes)
    }

    public static func fixturePlan(_ input: Input) -> BandNotesPlan {
        var plan = offlinePlan(input) ?? BandNotesPlan(notes: [])
        plan.notes.insert(.init(part: 1, role: BandRole.band.rawValue, text: "Fixture: start soft, everyone in at bar 1."), at: 0)
        return plan
    }

    public static func result(_ plan: BandNotesPlan, input: Input) throws -> ClaudeTaskResult<Output> {
        var repairs: [String] = []
        var output: Output = [:]
        let parts = input.project.sections.count
        for note in plan.notes {
            guard (1...parts).contains(note.part) else {
                repairs.append(String(format: NSLocalizedString("A note for part %d was outside the song and was left out.", comment: "AI repair"), note.part))
                continue
            }
            guard let role = BandRole(rawValue: note.role) else {
                repairs.append(String(format: NSLocalizedString("A note for the role “%@” was left out.", comment: "AI repair"), note.role))
                continue
            }
            let text = String(note.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(BandSheet.maxNoteLength))
            guard !text.isEmpty else { continue }
            if output[note.part - 1]?[role] != nil {
                repairs.append(String(format: NSLocalizedString("%@: only the first note for each role was kept.", comment: "AI repair"), input.project.sections[note.part - 1].name))
                continue
            }
            output[note.part - 1, default: [:]][role] = text
        }
        let count = output.values.reduce(0) { $0 + $1.count }
        return ClaudeTaskResult(output: output, explanation: String(format: NSLocalizedString("%d notes for the band.", comment: "Band sheet"), count),
                                repairs: Array(NSOrderedSet(array: repairs)) as? [String] ?? repairs, baseRevision: input.project.revision)
    }
}
