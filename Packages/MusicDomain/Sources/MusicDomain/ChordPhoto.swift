import Foundation

// MARK: - 57 · Chords from a photo (Claude vision) and section-aware chord charts

/// Claude's reading of a chord chart photo: the parts with their chord lines as written.
public struct ChordPhotoPlan: Codable, Equatable, Sendable {
    public struct Key: Codable, Equatable, Sendable { public var root: String; public var mode: String }
    public struct Part: Codable, Equatable, Sendable { public var name: String; public var lines: [String] }
    public var title: String
    public var key: Key
    public var sections: [Part]
    public var unreadable: [String]
    public var confidence: String
}

/// A chord chart split into parts (by "[Name]" lines), each parsed with `ChordTextParser`, and
/// written into the song: into the selected part or as new parts after the song.
public enum ChordSheetImport {
    public enum Target: Equatable, Sendable {
        /// Replace the chords of this part (bars beyond it are left out).
        case part(UUID)
        /// New parts after the song (an empty song uses its empty part first).
        case append
    }

    public enum ImportError: Error, LocalizedError, Equatable {
        case noChords
        public var errorDescription: String? {
            NSLocalizedString("Couldn't read chords. Try more light, or type them.", comment: "Chord import")
        }
    }

    public struct ParsedSection: Equatable, Sendable {
        /// The chart's name for the part ("" when the chart has none).
        public var name: String
        public var bars: [[Chord]]
        /// Symbols on chord lines that are not chords the app knows ("H7", "Xm").
        public var unparsed: [String]
        /// Lines without chords in a reading that should hold only chord lines.
        public var skippedLines: [String]
        public init(name: String, bars: [[Chord]], unparsed: [String] = [], skippedLines: [String] = []) {
            self.name = name; self.bars = bars; self.unparsed = unparsed; self.skippedLines = skippedLines
        }
    }

    /// A key read from a chart.
    public struct Key: Equatable, Sendable {
        public var root: Int
        public var minor: Bool
        public init(root: Int, minor: Bool) { self.root = root; self.minor = minor }
    }

    public struct Placed: Equatable, Sendable {
        public var name: String
        public var bars: Int
        public var sectionID: UUID
    }

    public struct Result: Sendable {
        public var project: Project
        public var placed: [Placed]
        /// Every correction (English; the app localizes it).
        public var repairs: [String]
    }

    public static let maxParts = maximumSections
    public static let maxBars = 64

    /// "[Verse]" → "Verse".
    static func header(_ line: String) -> String? {
        let value = line.trimmingCharacters(in: .whitespaces)
        guard value.count >= 3, value.count <= 62, value.hasPrefix("["), value.hasSuffix("]") else { return nil }
        let name = value.dropFirst().dropLast().trimmingCharacters(in: .whitespaces)
        return name.isEmpty || name.contains("[") || name.contains("]") ? nil : String(name)
    }

    static func isMark(_ token: String) -> Bool {
        if ["|", "|:", ":|", "%", "-", "/"].contains(token) { return true }
        let lowered = token.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "()"))
        for mark in ["x", "х", "×"] where lowered.hasPrefix(mark) || lowered.hasSuffix(mark) {
            if let count = Int(lowered.replacingOccurrences(of: mark, with: "")), (2...8).contains(count) { return true }
        }
        return false
    }

    /// Whether any chord in the text uses German naming (H for B).
    static func usesGerman(_ lines: [String]) -> Bool {
        lines.contains { line in ChordTextParser.tokens(line).contains { $0.hasPrefix("H") && ChordTextParser.chord($0, german: true) != nil } }
    }

    /// Parses one block of lines; `strict` lists lines that aren't chord lines.
    static func parse(name: String, lines: [String], german: Bool, strict: Bool) -> ParsedSection {
        var bars: [[Chord]] = [], unparsed: [String] = [], skipped: [String] = []
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            if let parsed = ChordTextParser.chordLine(trimmed, german: german) {
                bars += parsed
                for token in ChordTextParser.tokens(trimmed) where !isMark(token) && ChordTextParser.chord(token, german: german) == nil && !unparsed.contains(token) {
                    unparsed.append(String(token.prefix(24)))
                }
            } else if strict {
                skipped.append(String(trimmed.prefix(60)))
            }
        }
        return ParsedSection(name: name, bars: Array(bars.prefix(maximumSongBars)), unparsed: unparsed, skippedLines: skipped)
    }

    /// Splits text at "[Name]" lines and parses each part. Parts without chords are dropped.
    /// German naming is detected from the whole text unless set.
    public static func sections(fromText text: String, germanNaming: Bool? = nil) -> [ParsedSection] {
        let lines = text.components(separatedBy: .newlines)
        let german = germanNaming ?? usesGerman(lines)
        var blocks: [(name: String, lines: [String])] = [("", [])]
        for line in lines {
            if let name = header(line) { blocks.append((name, [])) } else { blocks[blocks.count - 1].lines.append(line) }
        }
        return blocks.map { parse(name: $0.name, lines: $0.lines, german: german, strict: false) }.filter { !$0.bars.isEmpty }
    }

    /// One part of a Claude reading (English names only: "H7" is not a chord here).
    public static func section(name: String, lines: [String]) -> ParsedSection {
        parse(name: cleanName(name), lines: lines, german: false, strict: true)
    }

    static func cleanName(_ name: String) -> String {
        String(name.replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
    }

    /// The reading as editable text: "[Verse]" then its chord lines, a blank line between parts.
    public static func text(_ plan: ChordPhotoPlan) -> String {
        plan.sections.prefix(maxParts).enumerated().map { index, part in
            let name = cleanName(part.name)
            let header = "[" + (name.isEmpty ? String(format: NSLocalizedString("Part %d", comment: "Chord import"), index + 1) : name) + "]"
            let lines = part.lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            return ([header] + lines).joined(separator: "\n")
        }.joined(separator: "\n\n")
    }

    /// True when the song has nothing yet: one part and no chords, beats, notes or recordings.
    public static func isEmptySong(_ project: Project) -> Bool {
        project.sections.count == 1 && (project.audioTracks ?? []).isEmpty
            && project.patterns.allSatisfy { $0.chords.isEmpty && $0.drums.isEmpty && ($0.notes ?? []).isEmpty }
    }

    /// The song with the chart's chords written by bars. Locked chords refuse; every cut is listed.
    public static func candidate(_ project: Project, sections: [ParsedSection], target: Target, key: Key? = nil) throws -> Result {
        try project.validate()
        guard project.tracks[0].locked != true else { throw BackingEditor.BackingError.harmonyLocked }
        var result = project
        var repairs: [String] = []
        for section in sections {
            for token in section.unparsed {
                repairs.append(section.name.isEmpty
                    ? String(format: NSLocalizedString("“%@” is not a chord the app knows and was skipped.", comment: "AI repair"), token)
                    : String(format: NSLocalizedString("%@: “%@” is not a chord the app knows and was skipped.", comment: "AI repair"), section.name, token))
            }
            for line in section.skippedLines {
                repairs.append(String(format: NSLocalizedString("%@: a line without chords was skipped: “%@”.", comment: "AI repair"), section.name.isEmpty ? "—" : section.name, line))
            }
        }
        let usable = sections.filter { !$0.bars.isEmpty }
        guard !usable.isEmpty else { throw ImportError.noChords }
        // The chart's key is used only for a song with no chords yet (and no scale chosen).
        if let key, result.scale == nil, result.patterns.allSatisfy({ $0.chords.isEmpty }), (0..<12).contains(key.root) {
            result.keyRoot = key.root; result.minor = key.minor
        }
        var placed: [Placed] = []
        switch target {
        case .part(let id):
            guard let section = result.sections.first(where: { $0.id == id }) else { throw MusicError.invalidProject }
            let bars = usable.flatMap(\.bars)
            let room = section.length / barTicks
            if bars.count > room {
                repairs.append(String(format: NSLocalizedString("%d bars did not fit in %@ and were left out.", comment: "AI repair"), bars.count - room, section.name))
            }
            let kept = Array(bars.prefix(room))
            try Arrangement.replaceHarmony(ChordTextParser.events(kept), in: section, project: &result)
            placed.append(Placed(name: section.name, bars: kept.count, sectionID: section.id))
        case .append:
            var queue = usable
            if isEmptySong(result), let first = queue.first {
                let bars = Array(first.bars.prefix(maxBars))
                if first.bars.count > maxBars { repairs.append(String(format: NSLocalizedString("%d bars of %@ did not fit: a song has at most 64 bars.", comment: "AI repair"), first.bars.count - maxBars, partName(first, index: 0))) }
                result = try Arrangement.resized(result, sectionID: result.sections[0].id, bars: bars.count)
                result.sections[0].name = partName(first, index: 0)
                try Arrangement.replaceHarmony(ChordTextParser.events(bars), in: result.sections[0], project: &result)
                placed.append(Placed(name: result.sections[0].name, bars: bars.count, sectionID: result.sections[0].id))
                queue.removeFirst()
            }
            for (offset, part) in queue.enumerated() {
                let index = placed.count + offset
                guard result.sections.count < maxParts else {
                    repairs.append(String(format: NSLocalizedString("Only %d parts fit: a song has at most %d parts.", comment: "AI repair"), placed.count, maxParts))
                    break
                }
                let room = maxBars - result.length / barTicks
                guard room > 0 else {
                    repairs.append(String(format: NSLocalizedString("%@ did not fit: a song has at most 64 bars.", comment: "AI repair"), partName(part, index: index)))
                    break
                }
                var bars = part.bars
                if bars.count > room {
                    repairs.append(String(format: NSLocalizedString("%d bars of %@ did not fit: a song has at most 64 bars.", comment: "AI repair"), bars.count - room, partName(part, index: index)))
                    bars = Array(bars.prefix(room))
                }
                try SectionEditing.append(name: partName(part, index: index), bars: bars.count, to: &result)
                guard let section = result.sections.last else { throw MusicError.invalidProject }
                try Arrangement.replaceHarmony(ChordTextParser.events(bars), in: section, project: &result)
                placed.append(Placed(name: section.name, bars: bars.count, sectionID: section.id))
            }
        }
        result.removeUnusedPatterns()
        try result.validate()
        return Result(project: result, placed: placed, repairs: repairs)
    }

    static func partName(_ section: ParsedSection, index: Int) -> String {
        section.name.isEmpty ? String(format: NSLocalizedString("Part %d", comment: "Chord import"), index + 1) : section.name
    }
}

public enum ChordPhotoTask: ClaudeTask {
    public struct Input: Sendable {
        /// The photo, already downscaled and re-encoded without metadata.
        public var image: Data
        public var mediaType: String
        public var project: Project
        public var target: ChordSheetImport.Target
        public var language: String
        public var variation: Int
        public init(image: Data, mediaType: String = "image/jpeg", project: Project, target: ChordSheetImport.Target, language: String, variation: Int = 0) {
            self.image = image; self.mediaType = mediaType; self.project = project; self.target = target; self.language = language; self.variation = variation
        }
    }
    public typealias Plan = ChordPhotoPlan
    public struct Output: Sendable {
        public var sheet: ChordSheetImport.Result
        public var sections: [ChordSheetImport.ParsedSection]
        /// The reading as editable text (re-parsed live by the app).
        public var text: String
        public var title: String
        /// The chart's key when it was clear.
        public var key: ChordSheetImport.Key?
        /// "high", "medium" or "low".
        public var confidence: String
        public var unreadable: [String]
    }

    public static let profile = ClaudeTaskProfile(id: "chord-photo", tier: .heavy, maxTokens: 4000, scopes: [.music, .image], deeper: true)
    static let keyRoots = ["", "C", "C#", "Db", "D", "D#", "Eb", "E", "F", "F#", "Gb", "G", "G#", "Ab", "A", "A#", "Bb", "B"]
    static let confidences = ["high", "medium", "low"]

    public static let instructions = """
    TASK: READ A CHORD CHART FROM A PHOTO
    The photo shows a chord chart, a songbook page or handwritten chords. Read only what is there; never invent chords.
    - sections: the chart's parts in order (Intro, Verse, Chorus… or "" when unnamed), each with its chord lines as \
    written, one string per line of the chart. Keep bar marks "|", repeats "|: :|" and "x2", and "%" for a repeated bar. \
    Leave out lyrics.
    - Write chord symbols with English letter names (German H = B, German B = Bb) and the qualities from CHORD SYMBOLS.
    - unreadable: short quotes of what you could not read or what is not a chord (capo notes, directions, smudges).
    - key: the chart's key when it is written or obvious from the chords; otherwise root "" and mode unknown.
    - confidence: high for a sharp printed chart, medium for clear handwriting, low for blurry or messy pages.
    - title: the song title on the page, or "".
    """

    public static var schema: JSONValue {
        Schema.object([
            "title": Schema.string(),
            "key": Schema.object(["root": Schema.oneOf(keyRoots), "mode": Schema.oneOf(["major", "minor", "unknown"])]),
            "sections": Schema.array(Schema.object(["name": Schema.string(), "lines": Schema.array(Schema.string("One chord line as written, e.g. \"| Dm | Bb | C | Dm |\""))])),
            "unreadable": Schema.array(Schema.string()),
            "confidence": Schema.oneOf(confidences),
        ])
    }

    public static func content(_ input: Input) throws -> [ClaudeContent] {
        let project = input.project
        var lines = [ClaudePipeline.header(task: "read the chord chart in the photo", language: input.language, variation: input.variation)]
        lines.append("Song key: \(ClaudeBacking.roots[project.keyRoot]) \(project.minor ? "minor" : "major")")
        lines.append("Parts now: " + project.sections.enumerated().map { "\($0.offset + 1). \($0.element.name) (\($0.element.length / barTicks) bars)" }.joined(separator: ", "))
        switch input.target {
        case .part(let id):
            let name = project.sections.first { $0.id == id }?.name ?? ""
            lines.append("The chords will replace part \"\(name)\"; read the whole chart anyway.")
        case .append:
            lines.append("The chart's parts will be added after the song.")
        }
        return [.image(input.image, mediaType: input.mediaType), .text(lines.joined(separator: "\n"))]
    }

    /// Offline, the app reads the photo with on-device text recognition instead.
    public static func offlinePlan(_ input: Input) -> ChordPhotoPlan? { nil }

    public static func fixturePlan(_ input: Input) -> ChordPhotoPlan {
        ChordPhotoPlan(title: "Fixture chart", key: .init(root: "D", mode: "minor"),
                       sections: [.init(name: "Verse", lines: ["| Dm | Bb | C | Dm |", "| Gm | A7 | Dm | Dm |"]),
                                  .init(name: "Chorus", lines: ["| Bb C | F A7 | Dm | Dm |"])],
                       unreadable: ["capo 2"], confidence: "medium")
    }

    public static func pitchClass(_ root: String) -> Int? {
        guard !root.isEmpty, let pitch = NoteLine.pitch(root + "4") else { return nil }
        return ((pitch % 12) + 12) % 12
    }

    public static func result(_ plan: ChordPhotoPlan, input: Input) throws -> ClaudeTaskResult<Output> {
        var repairs: [String] = []
        if plan.sections.count > ChordSheetImport.maxParts {
            repairs.append(String(format: NSLocalizedString("Only the first %d parts were used.", comment: "AI repair"), ChordSheetImport.maxParts))
        }
        let sections = plan.sections.prefix(ChordSheetImport.maxParts).map { ChordSheetImport.section(name: $0.name, lines: Array($0.lines.prefix(64))) }
        var key: ChordSheetImport.Key?
        if let root = pitchClass(plan.key.root), plan.key.mode == "major" || plan.key.mode == "minor" { key = .init(root: root, minor: plan.key.mode == "minor") }
        else if !plan.key.root.isEmpty, pitchClass(plan.key.root) == nil {
            repairs.append(String(format: NSLocalizedString("The key “%@” was not understood.", comment: "AI repair"), plan.key.root))
        }
        var confidence = plan.confidence
        if !confidences.contains(confidence) {
            repairs.append(String(format: NSLocalizedString("Unknown confidence “%@”; treated as low.", comment: "AI repair"), plan.confidence))
            confidence = "low"
        }
        let sheet = try ChordSheetImport.candidate(input.project, sections: sections, target: input.target, key: key)
        repairs += sheet.repairs
        let unreadable = plan.unreadable.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)) }.filter { !$0.isEmpty }.prefix(12)
        let bars = sheet.placed.reduce(0) { $0 + $1.bars }
        let explanation = String(format: NSLocalizedString("Read %d parts, %d bars of chords.", comment: "Chord photo"), sheet.placed.count, bars)
        let output = Output(sheet: sheet, sections: sections, text: ChordSheetImport.text(plan), title: String(plan.title.prefix(120)),
                            key: key, confidence: confidence, unreadable: Array(unreadable))
        return ClaudeTaskResult(output: output, explanation: explanation, repairs: repairs, baseRevision: input.project.revision)
    }
}
