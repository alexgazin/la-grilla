import Foundation

// MARK: - 59 · Where the Assistant sends a request

/// Exact commands stay on this iPhone (free, offline); edits of the song and new songs described
/// in words go to Claude. A pure function of the words and the song, so the order is testable.
public enum AssistantRoute: Equatable, Sendable {
    /// A command the rules on this iPhone do exactly: tempo, key, chords, jazz up, a sketch, a `Song:` form.
    case command
    /// Transpose the whole song by semitones (free, one Undo).
    case transpose(Int)
    /// An edit of the open song the parser on this iPhone understands (free, one Undo).
    case localEdit
    /// A song form with bars or chords the offline arranger reads exactly (Build a track).
    case offlineBuilder
    /// The music changed in words: Claude's bar edit over these song bars (0-based, inclusive).
    case claudeEdit(ClosedRange<Int>)
    /// Only the mix: the words this iPhone knows first, then Claude's mix task.
    case claudeMix
    /// A new song or track: the Claude composer with the words prefilled.
    case composer

    /// True for the routes that ask Claude.
    public var usesClaude: Bool {
        switch self {
        case .claudeEdit, .claudeMix, .composer: true
        case .command, .transpose, .localEdit, .offlineBuilder: false
        }
    }

    public static func route(_ text: String, project: Project, selectedSectionID: UUID?) -> AssistantRoute {
        let request = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty else { return .command }
        // 1. A detailed song form (parts with bars or chords): the offline arranger reads it exactly.
        if SongFormBrief.recognizes(request) {
            return (try? TrackBrief().suggesting(request)) != nil ? .offlineBuilder : .composer
        }
        // 2. Transpose, an exact command of its own.
        if let semitones = transposition(request) { return .transpose(semitones) }
        // 3. An edit the parser on this iPhone fully understands (or asks which part). 84: a new song described in words the parser
        // knows too ("an indie rock track with a catchy hook") is none.
        let section = selectedSectionID ?? project.sections.first?.id
        let asked = AssistantRequest(request), new = asked.isNewSong
        // 85: "add ghost notes", «снейр с оттяжкой»: how the whole song's drums are played (`DrumTouch`), understood on this iPhone. The words for
        // one part stay an edit of its strokes, and so does "more swing" alone, unless the song plays with a swing of its own: that one is heard.
        let touch = DrumTouchWords(request)
        // «Свинг на гоустах и хэте» names no new song, though "swing" is a kind of music too.
        let swings = new && touch.isWhole && touch.swing != nil && !AssistantRequest(["swing", "свинг"].reduce(request.lowercased()) { $0.replacingOccurrences(of: $1, with: "") }).isNewSong
        if !new || swings, touch.isWhole, touch.ghosts != nil || touch.movesSnare || touch.swing == .straight || project.drumTouch?.swing != nil, namedSections(request, project: project).isEmpty { return .claudeMix }
        if !new, SongEditParser.intent(request, project: project) == .edit {
            let plan = SongEditParser.plan(request, project: project, selectedSectionID: section)
            if plan.needsClarification && plan.problems.isEmpty { return .localEdit }
            // 65: a plan that changes nothing you can hear (the drums of a bar that only plays a fill)
            // is no local edit; Claude reads the words instead.
            if plan.isApplicable {
                guard let candidate = try? SongEditor.apply(plan, to: project) else { return .localEdit }
                if SongEditDiff.audible(before: project, after: candidate) { return .localEdit }
            }
        }
        // 4. The Assistant's own commands: tempo, key, chords, jazz up, a sketch.
        if let section, commandWorks(request, project: project, sectionID: section) { return .command }
        // 5. Words for Claude.
        // 84: over a song with nothing in it, words that describe music are the new song («грустное пианино, дождь за окном»). "Add strings" stays an edit.
        let blank = !project.patterns.contains { !$0.chords.isEmpty || !$0.drums.isEmpty || !($0.notes ?? []).isEmpty } && (project.audioTracks ?? []).isEmpty
        let described = blank && asked.describesASong
        if new || (described && asked.noun != nil) { return .composer }
        if isMixOnly(request, project: project) { return .claudeMix }
        return described ? .composer : .claudeEdit(bars(for: request, project: project, selectedSectionID: section))
    }

    // MARK: Exact commands

    /// "transpose up 2", «транспонируй на 2»: the semitones, or nil.
    public static func transposition(_ text: String) -> Int? {
        let lower = text.lowercased()
        guard ["transpos", "транспон"].contains(where: { stem in lower.contains(stem) }) else { return nil }
        let match = CommandMatcher.rank(text).first { candidate in candidate.command == .transpose }
        guard case .semitones(let value)? = match?.argument else { return nil }
        return value
    }

    /// The Assistant's own commands answer (or ask how chords fill a part). A real error on an
    /// understood command is shown here too, unless the words ask for a new song.
    static func commandWorks(_ text: String, project: Project, sectionID: UUID) -> Bool {
        do {
            _ = try AssistantEngine.propose(text, project: project, sectionID: sectionID)
            return true
        } catch AssistantError.ambiguous {
            return true
        } catch AssistantError.unsupported {
            return false
        } catch {
            return !isNewSong(text)
        }
    }

    // MARK: Words

    static func words(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "ё", with: "е")
            .split(whereSeparator: { character in !(character.isLetter || character.isNumber || character == "-") }).map(String.init)
    }

    static func has(_ words: [String], _ stems: [String]) -> Bool {
        words.contains { word in stems.contains { stem in word.hasPrefix(stem) } }
    }

    /// A request for new music: «сочини трек в стиле лоу-фай», "write a song: verse–chorus" (`AssistantRequest` reads the words).
    public static func isNewSong(_ text: String) -> Bool { AssistantRequest(text).isNewSong }

    static let mixStems = ["mix", "микс", "свед", "мастер", "master", "громкост", "volume", "loudness", "панорам", "panning", "эквал", "компресс", "compress", "reverb", "реверб", "лимитер", "limiter"]

    /// Only the mix: words this iPhone fully reads as mix changes, or plain mixing words.
    public static func isMixOnly(_ text: String, project: Project) -> Bool {
        guard namedSections(text, project: project).isEmpty else { return false }
        let parsed = MixWords.understand(text, project: project)
        if !parsed.actions.isEmpty && parsed.unknown.isEmpty { return true }
        let list = words(text)
        return has(list, mixStems) || list.contains("eq")
    }

    // MARK: Scope

    static let sectionKinds: [[String]] = [
        ["pre-chorus", "prechorus", "предприпев"], ["chorus", "refrain", "припев", "рефрен"], ["verse", "куплет"],
        ["bridge", "бридж"], ["intro", "интро", "вступлен"], ["outro", "аутро", "концовк", "coda", "кода"],
        ["drop", "дроп"], ["break", "брейк"], ["hook", "хук"],
    ]
    static let songWords = ["song", "песн", "track", "трек", "whole", "entire", "everywhere", "весь", "всю", "везде"]

    /// Indices of the parts the words name, by name or by kind (chorus, «припев»…).
    public static func namedSections(_ text: String, project: Project) -> [Int] {
        let lower = text.lowercased().replacingOccurrences(of: "ё", with: "е")
        return project.sections.indices.filter { index in
            let name = project.sections[index].name.lowercased().replacingOccurrences(of: "ё", with: "е")
            if let kind = sectionKinds.first(where: { stems in stems.contains { stem in name.contains(stem) } }) {
                return kind.contains { stem in lower.contains(stem) }
            }
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.count >= 3 && lower.contains(trimmed)
        }
    }

    /// The bars a Claude edit works on: the whole song when the words name it, the one part they
    /// name, else the selected part.
    public static func bars(for text: String, project: Project, selectedSectionID: UUID?) -> ClosedRange<Int> {
        let total = max(1, project.length / barTicks)
        let whole = 0...(total - 1)
        if has(words(text), songWords) { return whole }
        let named = namedSections(text, project: project)
        if named.count > 1 { return whole }
        let index = named.first ?? project.sections.firstIndex { section in section.id == selectedSectionID } ?? 0
        guard project.sections.indices.contains(index) else { return whole }
        let section = project.sections[index]
        let first = section.start / barTicks
        return first...max(first, (section.start + section.length) / barTicks - 1)
    }
}
