import Foundation

// MARK: - 57 · Lyrics → song form

/// A song form planned from lyrics. Parts refer to lyric lines by number (from 1, counting
/// only lines with words), so the words are never rewritten; 0…0 is an instrumental part.
public struct LyricsFormPlan: Codable, Equatable, Sendable {
    public struct Part: Codable, Equatable, Sendable {
        public var name: String
        /// intro, verse, chorus, bridge or outro.
        public var role: String
        public var firstLine: Int
        public var lastLine: Int
        public var bars: Int
        public var chords: [BackingPlan.ChordStep]
        public var rhythm: String
        public var bass: String
        public var texture: String
        public var energy: String
        public init(name: String, role: String, firstLine: Int, lastLine: Int, bars: Int, chords: [BackingPlan.ChordStep], rhythm: String, bass: String, texture: String, energy: String) {
            self.name = name; self.role = role; self.firstLine = firstLine; self.lastLine = lastLine; self.bars = bars
            self.chords = chords; self.rhythm = rhythm; self.bass = bass; self.texture = texture; self.energy = energy
        }
    }
    public var explanation: String
    public var title: String
    public var sections: [Part]
    public init(explanation: String, title: String, sections: [Part]) { self.explanation = explanation; self.title = title; self.sections = sections }
}

public enum LyricsForm {
    public enum Mode: String, CaseIterable, Sendable {
        /// The song's parts stay; each gets the words of one part of the plan in order.
        case attach
        /// The plan's parts become the song's form (chords and backing are written).
        case replace
    }
    public static let roles = ["intro", "verse", "chorus", "bridge", "outro"]
    public static let maxLines = 120

    /// One part of the result, for the preview.
    public struct PartPreview: Equatable, Sendable, Identifiable {
        public var id: Int
        public var name: String
        public var role: String
        /// The part's first lyric line ("" for an instrumental part).
        public var firstLine: String
        public var lines: Int
        public var bars: Int
        public var chords: String
        /// The same words as an earlier part (a repeated chorus).
        public var repeats: Bool
    }

    public struct Result: Sendable {
        public var project: Project
        public var parts: [PartPreview]
        public var title: String
        public var repairs: [String]
    }

    /// The lyric lines that have words, in order (at most 120, each at most 200 characters).
    public static func lines(_ text: String) -> [String] {
        Array(text.components(separatedBy: .newlines).map { String($0.trimmingCharacters(in: .whitespaces).prefix(200)) }.filter { !$0.isEmpty }.prefix(maxLines))
    }

    /// Stanzas as line numbers (from 1): split on empty lines; one long stanza is cut every 4 lines.
    public static func stanzas(_ text: String) -> [[Int]] {
        var result: [[Int]] = [[]]
        var number = 0
        for raw in text.components(separatedBy: .newlines) {
            if raw.trimmingCharacters(in: .whitespaces).isEmpty { if !(result.last?.isEmpty ?? true) { result.append([]) }; continue }
            number += 1
            guard number <= maxLines else { break }
            result[result.count - 1].append(number)
        }
        result.removeAll { $0.isEmpty }
        if result.count == 1, result[0].count > 8 {
            result = stride(from: 0, to: result[0].count, by: 4).map { Array(result[0][$0..<min(result[0].count, $0 + 4)]) }
        }
        return result
    }

    /// A line without case, punctuation or extra spaces, for finding repeats.
    static func key(_ line: String) -> String {
        line.lowercased().replacingOccurrences(of: "ё", with: "е").split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
    }

    /// Bars for a number of syllables: about 6 syllables per bar, rounded up to 4, 8 or 16.
    public static func bars(forSyllables count: Int) -> Int {
        let raw = max(1, Int((Double(count) / 6).rounded(.up)))
        return raw <= 4 ? 4 : raw <= 8 ? 8 : 16
    }

    static func role(_ name: String) -> RulesBackingComposer.Role {
        switch name {
        case "intro": .intro
        case "chorus": .chorus
        case "bridge": .bridge
        case "outro": .outro
        default: .verse
        }
    }

    /// The form on this iPhone: a repeated stanza (or one with a line sung twice) is the chorus,
    /// a new stanza after the second chorus is the bridge; bars from the syllables.
    public static func offline(_ text: String, project: Project? = nil) -> LyricsFormPlan {
        let all = lines(text)
        var groups = stanzas(text)
        guard !all.isEmpty, !groups.isEmpty else { return LyricsFormPlan(explanation: "", title: "", sections: []) }
        if groups.count > maximumSections {
            groups = Array(groups.prefix(maximumSections - 1)) + [groups.dropFirst(maximumSections - 1).flatMap { $0 }]
        }
        let lineKeys: [[String]] = groups.map { group in group.map { line in LyricsForm.key(all[line - 1]) } }
        let keys = lineKeys.map { $0.joined(separator: "/") }
        var counts: [String: Int] = [:]
        for stanza in keys { counts[stanza, default: 0] += 1 }
        var roles: [String] = []
        for index in groups.indices {
            var seen: [String: Int] = [:]
            for line in lineKeys[index] { seen[line, default: 0] += 1 }
            let repeatedLine = seen.values.contains { $0 >= 2 }
            roles.append((counts[keys[index]] ?? 0) >= 2 || repeatedLine ? "chorus" : "verse")
        }
        var choruses = 0
        for index in roles.indices {
            if roles[index] == "chorus" { choruses += 1 }
            else if choruses >= 2 && index + 1 < roles.count { roles[index] = "bridge"; break }
        }
        var sizes = groups.map { group in LyricsForm.bars(forSyllables: group.reduce(0) { total, line in total + Syllables.count(all[line - 1]) }) }
        for size in [16, 8] where sizes.reduce(0, +) > 64 {
            for index in sizes.indices.reversed() where sizes[index] == size && sizes.reduce(0, +) > 64 { sizes[index] = size / 2 }
        }
        while sizes.reduce(0, +) > 64, groups.count > 1 {
            let last = groups.removeLast(); groups[groups.count - 1] += last
            sizes.removeLast(); roles.removeLast()
        }
        let song = project ?? Project()
        let palette = song.scale != nil ? ScaleChords.strip(song) : SongFormBrief.diatonic(keyRoot: song.keyRoot, minor: song.minor)
        let genre = song.scale?.layout != nil ? BeatPreset.Genre.acoustic
            : song.sections.compactMap { $0.backing?.rhythm }.compactMap(BeatPreset.preset).first?.genre ?? .pop
        let (texture, bass) = RulesBackingComposer.defaults(for: genre)
        let beat = RulesBackingComposer.rhythm(for: genre, bpm: song.bpm, kit: HandDrums.kit(of: song))?.id ?? "none"
        let verses = roles.filter { $0 == "verse" }.count
        var verseNumber = 0
        let parts = groups.indices.map { index -> LyricsFormPlan.Part in
            let role = roles[index]
            let name: String
            switch role {
            case "chorus": name = NSLocalizedString("Chorus", comment: "Section name")
            case "bridge": name = NSLocalizedString("Bridge", comment: "Section name")
            default:
                verseNumber += 1
                name = verses > 1 ? String(format: NSLocalizedString("Verse %d", comment: "Section name"), verseNumber) : NSLocalizedString("Verse", comment: "Section name")
            }
            var chords: [BackingPlan.ChordStep] = []
            if !palette.isEmpty {
                for degree in RulesBackingComposer.degrees(LyricsForm.role(role), minor: song.minor) {
                    chords.append(BackingPlan.ChordStep(symbol: ClaudeBacking.symbol(palette[degree % palette.count]), beats: 4))
                }
            }
            let group = groups[index]
            return LyricsFormPlan.Part(name: name, role: role, firstLine: group.first ?? 0, lastLine: group.last ?? 0, bars: sizes[index], chords: chords,
                                       rhythm: beat, bass: bass.rawValue, texture: texture.rawValue, energy: RulesBackingComposer.energy(LyricsForm.role(role)).rawValue)
        }
        var titleLine = all[0]
        if let chorus = parts.first(where: { $0.role == "chorus" }), chorus.firstLine >= 1 { titleLine = all[chorus.firstLine - 1] }
        let trim = CharacterSet.punctuationCharacters.union(.whitespaces)
        let title = String(titleLine.trimmingCharacters(in: trim).prefix(40))
        let explanation = choruses > 0
            ? String(format: NSLocalizedString("%d parts from %d stanzas; the repeated stanza is the chorus.", comment: "Lyrics form"), parts.count, groups.count)
            : String(format: NSLocalizedString("%d parts from %d stanzas.", comment: "Lyrics form"), parts.count, groups.count)
        return LyricsFormPlan(explanation: explanation, title: title, sections: parts)
    }

    /// 84: a locked track plays on over the song's parts, so they stay and take the words.
    static func mode(_ asked: Mode, in project: Project) -> Mode {
        asked == .replace && BackingBrief.holdsLockedMusic(project) ? .attach : asked
    }

    /// The song with the plan applied. The words always come from the pasted lyrics by line
    /// number; every correction to the plan is listed.
    public static func candidate(_ plan: LyricsFormPlan, text: String, project: Project, mode: Mode) throws -> Result {
        try project.validate()
        let all = lines(text)
        guard !all.isEmpty else { throw ClaudeComposerError.invalidAnswer(NSLocalizedString("no lyrics", comment: "AI composer")) }
        guard !plan.sections.isEmpty else { throw ClaudeComposerError.invalidAnswer(NSLocalizedString("no parts", comment: "AI composer")) }
        var repairs: [String] = []
        let asked = mode, mode = Self.mode(mode, in: project)
        if mode != asked { repairs.append(NSLocalizedString("The song has locked tracks, so its parts stay and the words go on them.", comment: "AI repair")) }
        var parts = plan.sections
        for index in parts.indices {
            let name = parts[index].name.trimmingCharacters(in: .whitespacesAndNewlines)
            parts[index].name = String((name.isEmpty ? NSLocalizedString("Part", comment: "Section name") : name).prefix(60))
            if !roles.contains(parts[index].role) {
                repairs.append(String(format: NSLocalizedString("%@: unknown role, treated as a verse.", comment: "AI repair"), parts[index].name))
                parts[index].role = "verse"
            }
        }
        // Lines: in order, each once; a part may repeat an earlier part's lines exactly (a chorus again).
        var ranges: [ClosedRange<Int>?] = []
        var cursor = 1, gap = false, overlap = false
        for part in parts {
            var first = part.firstLine, last = part.lastLine
            if first <= 0 && last <= 0 { ranges.append(nil); continue }
            if first <= 0 { first = cursor }
            if last < first { last = first }
            if first < cursor, first <= all.count,
               let earlier = ranges.compactMap({ $0 }).first(where: { $0.lowerBound == first && $0.upperBound == min(last, all.count) }) {
                ranges.append(earlier); continue
            }
            if first < cursor { overlap = true; first = cursor }
            guard first <= all.count else {
                repairs.append(String(format: NSLocalizedString("%@ points past the last line and has no words.", comment: "AI repair"), part.name))
                ranges.append(nil); continue
            }
            if first > cursor {
                gap = true
                if let previous = ranges.lastIndex(where: { $0 != nil }), let range = ranges[previous], range.upperBound == cursor - 1 { ranges[previous] = range.lowerBound...(first - 1) }
                else { first = cursor }
            }
            last = min(max(last, first), all.count)
            ranges.append(first...last); cursor = last + 1
        }
        if cursor <= all.count {
            gap = true
            if let previous = ranges.lastIndex(where: { $0 != nil }), let range = ranges[previous], range.upperBound == cursor - 1 { ranges[previous] = range.lowerBound...all.count }
            else if let first = ranges.indices.first { ranges[first] = 1...all.count }
        }
        if gap { repairs.append(NSLocalizedString("Lines that no part covered joined the part before them.", comment: "AI repair")) }
        if overlap { repairs.append(NSLocalizedString("Parts that shared lines were moved apart.", comment: "AI repair")) }
        // Bars.
        for index in parts.indices where !(1...16).contains(parts[index].bars) {
            let bars = min(16, max(1, parts[index].bars))
            repairs.append(String(format: NSLocalizedString("%@ was given %d bars.", comment: "AI repair"), parts[index].name, bars))
            parts[index].bars = bars
        }
        // How many parts fit.
        let limit = mode == .replace ? ClaudeBacking.maxParts : project.sections.count
        var total = mode == .replace ? 0 : project.length / barTicks
        var kept = 0
        for part in parts {
            if kept >= limit { break }
            if mode == .replace && total + part.bars > ClaudeBacking.maxBars { break }
            total += part.bars; kept += 1
        }
        kept = max(1, kept)
        if kept < parts.count {
            let dropped = ranges[kept...].compactMap { $0 }
            if let lastLine = dropped.map(\.upperBound).max(), let target = ranges[..<kept].lastIndex(where: { $0 != nil }), let range = ranges[target], lastLine > range.upperBound {
                ranges[target] = range.lowerBound...lastLine
            } else if let lastLine = dropped.map(\.upperBound).max(), ranges[..<kept].allSatisfy({ $0 == nil }) {
                ranges[0] = 1...lastLine
            }
            repairs.append(String(format: NSLocalizedString("Only %d parts fit; the remaining lines joined the last of them.", comment: "AI repair"), kept))
            parts = Array(parts.prefix(kept)); ranges = Array(ranges.prefix(kept))
        }
        func words(_ range: ClosedRange<Int>?) -> String? {
            guard let range else { return nil }
            return String(range.map { all[$0 - 1] }.joined(separator: "\n").prefix(4000))
        }
        var result: Project
        switch mode {
        case .replace:
            let backing = BackingPlan(title: plan.title, tempo: Int(project.bpm.rounded()),
                                      key: .init(root: ClaudeBacking.roots[project.keyRoot], mode: project.minor ? "minor" : "major"),
                                      sections: parts.map { BackingPlan.Part(name: $0.name, bars: $0.bars, chords: $0.chords, rhythm: $0.rhythm, bass: $0.bass, texture: $0.texture, energy: $0.energy) },
                                      explanation: plan.explanation)
            let built = try ClaudeBacking.candidate(backing, brief: BackingBrief(keepKeyAndTempo: true, form: .free), project: project)
            repairs += built.repairs
            result = built.project
            for index in result.sections.indices where index < ranges.count { result.sections[index].lyrics = words(ranges[index]) }
        case .attach:
            result = project
            for index in parts.indices where index < result.sections.count {
                result.sections[index].lyrics = words(ranges[index])
                let section = result.sections[index]
                guard BackingEditor.chordSlots(result, sectionID: section.id).isEmpty, result.tracks[0].locked != true, !parts[index].chords.isEmpty else { continue }
                var slots: [BackingEditor.ChordSlot] = []
                for step in parts[index].chords.prefix(64) {
                    if let chord = try? Chord.parse(step.symbol) { slots.append(.init(ScaleChords.nearest(chord, in: result), beats: min(64, max(1, step.beats)))) }
                    else { repairs.append(String(format: NSLocalizedString("%@: the chord %@ was not understood.", comment: "AI repair"), section.name, step.symbol)) }
                }
                if !slots.isEmpty { try BackingEditor.writeChords(slots, sectionID: section.id, fill: true, in: &result) }
            }
        }
        result.removeUnusedPatterns()
        try result.validate()
        var previews: [PartPreview] = []
        for (index, section) in result.sections.enumerated() where index < parts.count {
            let range = ranges[index]
            let earlier = ranges[..<index].contains { $0 != nil && $0 == range }
            let chords = BackingEditor.chordSlots(result, sectionID: section.id).prefix(8).map { $0.chord.symbol }.joined(separator: " ")
            previews.append(PartPreview(id: index, name: section.name, role: parts[index].role, firstLine: range.map { all[$0.lowerBound - 1] } ?? "",
                                        lines: range?.count ?? 0, bars: section.length / barTicks, chords: chords, repeats: earlier))
        }
        let title = String(plan.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        return Result(project: result, parts: previews, title: title, repairs: repairs)
    }
}

public enum LyricsFormTask: ClaudeTask {
    public struct Input: Sendable {
        public var text: String
        public var project: Project
        public var mode: LyricsForm.Mode
        public var language: String
        public var style: String?
        public var variation: Int
        public init(text: String, project: Project, mode: LyricsForm.Mode, language: String, style: String? = nil, variation: Int = 0) {
            self.text = text; self.project = project; self.mode = mode; self.language = language; self.style = style; self.variation = variation
        }
    }
    public typealias Plan = LyricsFormPlan
    public typealias Output = LyricsForm.Result

    public static let profile = ClaudeTaskProfile(id: "lyrics-form", tier: .heavy, maxTokens: 8000, scopes: [.music, .lyrics])

    public static let instructions = """
    TASK: A SONG FORM FROM LYRICS
    Read the numbered lyric lines and plan the song's parts. Never rewrite, translate or quote the lyrics: refer \
    to lines only by their numbers.
    - Each part covers lines firstLine..lastLine; parts follow the lyrics in order and every line belongs to a part. \
    A chorus sung again may repeat the same line numbers. An instrumental intro or outro has firstLine 0 and lastLine 0.
    - role: intro, verse, chorus, bridge or outro. A stanza that repeats, or that repeats a line, is usually the chorus.
    - bars: 1–16 per part, at most 64 in total; about 6 syllables fit a bar; use 4, 8 or 16 bars.
    - chords: steps {symbol, beats}; the beats of a part add up to bars × 4 or repeat to fill it. Choruses lift, \
    a bridge contrasts. Stay in the key or scale.
    - rhythm, bass, texture, energy from the primer's lists; intros and outros calm, choruses denser than verses.
    - title: a short song title from the words (not a whole line). explanation: one or two sentences.
    """

    public static var schema: JSONValue {
        let chord = Schema.object(["symbol": Schema.string("Chord symbol such as Am, F#m7, Bbmaj7"), "beats": Schema.int("Length in beats; 4 beats = 1 bar")])
        let part = Schema.object([
            "name": Schema.string("Part name in the musician's language"),
            "role": Schema.oneOf(LyricsForm.roles),
            "firstLine": Schema.int("First lyric line number, or 0 for an instrumental part"),
            "lastLine": Schema.int("Last lyric line number, or 0 for an instrumental part"),
            "bars": Schema.int(), "chords": Schema.array(chord),
            "rhythm": Schema.oneOf(BeatPreset.library.map(\.id) + ["none"]),
            "bass": Schema.oneOf(BassStyle.allCases.map(\.rawValue)),
            "texture": Schema.oneOf(ChordTexture.allCases.map(\.rawValue)),
            "energy": Schema.oneOf(SectionEnergy.allCases.map(\.rawValue)),
        ])
        return Schema.object(["explanation": Schema.string("One or two sentences in the musician's language"), "title": Schema.string(), "sections": Schema.array(part)])
    }

    public static func content(_ input: Input) throws -> [ClaudeContent] {
        let all = LyricsForm.lines(input.text)
        var lines = [ClaudePipeline.header(task: "plan a song form from lyrics", language: input.language, variation: input.variation)]
        switch LyricsForm.mode(input.mode, in: input.project) {
        case .attach: lines.append("The song keeps its \(input.project.sections.count) parts in order; plan at most \(input.project.sections.count) parts that fit them.")
        case .replace: lines.append("Plan a new form of at most \(ClaudeBacking.maxParts) parts and \(ClaudeBacking.maxBars) bars; the song's music will be rewritten.")
        }
        var lyric = ["Lyrics (\(all.count) lines; an empty line separates stanzas):"]
        for (index, stanza) in LyricsForm.stanzas(input.text).enumerated() {
            if index > 0 { lyric.append("") }
            lyric += stanza.map { "[\($0)] \(all[$0 - 1]) (\(Syllables.count(all[$0 - 1])) syllables)" }
        }
        lines.append(lyric.joined(separator: "\n"))
        lines.append("Song now:\n" + SongDigest.text(input.project, focus: .song, detail: [.harmony, .backing]))
        if let style = input.style, !style.isEmpty { lines.append("Musician usually: " + style) }
        return [.text(lines.joined(separator: "\n"))]
    }

    public static func offlinePlan(_ input: Input) -> LyricsFormPlan? {
        let plan = LyricsForm.offline(input.text, project: input.project)
        return plan.sections.isEmpty ? nil : plan
    }

    public static func fixturePlan(_ input: Input) -> LyricsFormPlan {
        var plan = LyricsForm.offline(input.text, project: input.project)
        plan.explanation = "Fixture: verses and a repeated chorus from the stanzas."
        return plan
    }

    public static func result(_ plan: LyricsFormPlan, input: Input) throws -> ClaudeTaskResult<LyricsForm.Result> {
        let result = try LyricsForm.candidate(plan, text: input.text, project: input.project, mode: input.mode)
        return ClaudeTaskResult(output: result, explanation: String(plan.explanation.prefix(400)), repairs: result.repairs, baseRevision: input.project.revision)
    }
}
