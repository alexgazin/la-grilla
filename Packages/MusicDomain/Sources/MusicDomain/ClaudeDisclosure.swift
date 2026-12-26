import Foundation

// MARK: - 66 · AI surfaces and AI compliance (December 2026 guidelines report, P0 and #47)

/// 66 · The AI table (`AI.strings`, RU and EN): the consent sheet, the "Claude · Anthropic" mark,
/// the working statuses and the "What changed" lines. Its own table, so the other groups' strings
/// never conflict with it.
public enum AIStrings {
    public static let table = "AI"
    /// The localized text of `key`, formatted with `args` when there are any.
    public static func t(_ key: String, _ args: CVarArg...) -> String {
        let text = NSLocalizedString(key, tableName: table, bundle: .main, comment: "AI")
        return args.isEmpty ? text : String(format: text, arguments: args)
    }
}

/// 66 · What the consent sheet says before the first request of a kind of data goes to Claude
/// (App Store 5.1.2(i), since 13 Nov 2025; 5.1.1(ii) withdrawal; Anthropic Usage Policy). Every
/// line is an English key of the AI table; the facts match docs/privacy and the proxy.
public enum ClaudeDisclosure {
    /// The quiet mark on every Claude screen and result: people know they deal with an AI.
    /// A name, never translated.
    public static let mark = "Claude · Anthropic"
    /// What VoiceOver reads for the mark.
    public static let markSpoken = "Made with Claude, an AI model by Anthropic"
    /// The label of everything the rules on this iPhone made (never mistaken for Claude).
    public static let onDevice = "On this iPhone"
    public static let onDeviceSpoken = "Made on this iPhone, without Claude"

    /// The two choices of the sheet.
    public static let send = "Send to Claude"
    public static let notNowOnDevice = "Not now — on this iPhone"
    /// When the feature has no version on this iPhone (reading chords from a photo).
    public static let notNow = "Not now"

    public static let title = "Send to Claude?"
    public static let lead = "Claude is an AI model made by Anthropic. Before anything is sent, here is what this feature shares:"
    /// Always sent with a request that has words in it.
    public static let typed = "The words of your request, when you write one"

    /// The kinds a request sends, the typed words first: English keys (the scope's own titles are
    /// keys of the main and Whole song tables, as before).
    public static func sent(_ scope: ClaudeDataScope) -> [String] { [typed] + scope.titles }

    /// What never leaves the iPhone with this request. Lyrics are named unless the feature reads them.
    public static func neverSent(_ scope: ClaudeDataScope) -> String {
        scope.contains(.lyrics)
            ? "Never sent: audio or voice recordings, the project name, your name, contacts or other projects."
            : "Never sent: audio or voice recordings, your lyrics, the project name, your name, contacts or other projects."
    }

    /// Where the request goes: the La Grilla server (test access, an access code) or Anthropic
    /// directly with the musician's own key.
    public static func destination(throughServer: Bool) -> String {
        throughServer
            ? "Where: to Anthropic over HTTPS, through the La Grilla server."
            : "Where: straight to Anthropic over HTTPS, with your own key."
    }

    /// Who keeps it and whether it trains a model (Anthropic's commercial terms; the proxy never logs bodies).
    public static func retention(throughServer: Bool) -> String {
        throughServer
            ? "The La Grilla server passes requests on and counts them; it does not store them. Anthropic deletes API requests within 30 days (longer only to enforce its usage policy or the law) and does not train its models on them."
            : "Anthropic deletes API requests within 30 days (longer only to enforce its usage policy or the law) and does not train its models on them."
    }

    public static let withdraw = "You can take this back at any time in Settings › Claude. Without it, the versions on this iPhone keep working, and nothing you pay for depends on it."
    public static let policies = "Privacy policies"
    public static let ourPolicy = "La Grilla privacy policy"
    public static let anthropicPolicy = "Anthropic privacy policy"

    /// La Grilla's privacy policy (the same page Settings links to), in the app's language.
    public static func privacyPolicy(russian: Bool) -> URL {
        URL(string: "https://github.com/alexgazin/la-grilla/blob/main/docs/privacy/" + (russian ? "ru" : "en") + ".md")!
    }
    public static let anthropicPrivacy = URL(string: "https://www.anthropic.com/legal/privacy")!

    /// Settings › Claude: one row per kind that was allowed, each can be taken back alone.
    public static let kinds: [ClaudeDataScope] = [.music, .notes, .lyrics, .image, .styleMemory, .words]
}

/// 66 · The working card's line: what Claude is doing for this feature, not "Processing…"
/// (HIG Generative AI). The request is first on its way, then the task's own line, then a note
/// that long answers take a while, with Stop beside it.
public enum ClaudeProgress {
    /// Seconds spent "sending" before the task's own line.
    public static let sending: Double = 1.5
    /// Seconds after which the card says a long answer is normal.
    public static let slow: Double = 20

    public static let sendingLine = "Sending to Claude (Anthropic)…"
    public static let slowLine = "Still working: long answers take up to a minute. Stop at any time."
    public static let fallbackLine = "Claude is working on your request…"
    public static let onDeviceLine = "Working on this iPhone…"

    /// The line of each Claude task, by its profile id (an English key of the AI table).
    public static let lines: [String: String] = [
        "bar-edit": "Claude is rewriting the chosen bars…",
        "backing": "Claude is planning the backing, part by part…",
        "mix-words": "Claude is adjusting the mix…",
        "melody": "Claude is writing melody variants…",
        "phrase-backing": "Claude is writing a backing for your phrase…",
        "part-variants": "Claude is writing new versions of the part…",
        "part-variants-melody": "Claude is writing new versions of the melody…",
        "continue": "Claude is continuing your idea…",
        "lyrics-form": "Claude is fitting the lyrics to the parts…",
        "rhymes": "Claude is looking for rhymes…",
        "explain": "Claude is reading the harmony of the song…",
        "doctor": "Claude is checking the arrangement…",
        "teacher": "Claude is checking your progression…",
        "publish": "Claude is writing titles and a description…",
        "publish-lyrics": "Claude is writing titles and a description from the lyrics…",
        "chord-photo": "Claude is reading the chords in the photo…",
        "band-notes": "Claude is writing notes for the band…",
        "tape": "Claude is tuning the tape…",
        "track-brief": "Claude is reading your description…",
        "voice-tidy": "Claude is tidying the sung notes…",
        "song-plan": "Claude is planning the form and the chords…",
        "guide-melody": "Claude is writing the guide melody…",
        "lyrics-draft": "Claude is drafting the words…",
    ]

    /// The line `elapsed` seconds into a request for `task` (nil: a request on this iPhone).
    public static func status(task: String?, elapsed: Double) -> String {
        guard let task else { return onDeviceLine }
        if elapsed < sending { return sendingLine }
        if elapsed >= slow { return slowLine }
        return lines[task] ?? fallbackLine
    }
}

/// 66 · What a proposal changes, bar by bar: the diff shown on the preview's bar strip (changed
/// bars lit, the old chord struck through above the new one) and the short "What changed" lines
/// said after Apply ("Bars 5–8: Am → F, G → Gsus4").
public struct AIChangeSummary: Equatable, Sendable {
    public struct Bar: Equatable, Sendable, Identifiable {
        /// The song bar, from 0.
        public var index: Int
        public var section: String
        public var before: [String]
        public var after: [String]
        /// The parts whose notes change in this bar (chords included as `.harmony`).
        public var parts: [TrackRole]
        public var id: Int { index }
        public var chordsChanged: Bool { before != after }
        public var changed: Bool { chordsChanged || !parts.isEmpty }
    }

    /// Every bar of the scope (or the song), in order.
    public var bars: [Bar]
    public var tempoBefore: Double, tempoAfter: Double
    public var keyBefore: String, keyAfter: String
    /// The parts' names or lengths differ.
    public var formChanged: Bool
    public var formAfter: [String]
    /// A track's sound or mix differs, or a track was added or removed.
    public var soundChanged: Bool

    /// `scope`: the bars the request worked on (0-based, inclusive); nil for the whole song.
    public init(before: Project, after: Project, scope: ClosedRange<Int>? = nil, spelling: PitchSpelling = .automatic) {
        let count = max(before.length, after.length) / barTicks
        let range: ClosedRange<Int>? = {
            guard count > 0 else { return nil }
            guard let scope else { return 0...(count - 1) }
            let low = max(0, min(scope.lowerBound, count - 1)), high = max(low, min(scope.upperBound, count - 1))
            return low...high
        }()
        let diff = SongEditDiff(before: before, after: after)
        var changedParts: [Int: Set<TrackRole>] = [:]
        func role(_ id: UUID) -> TrackRole? { (after.tracks.first { $0.id == id } ?? before.tracks.first { $0.id == id })?.role }
        for event in diff.added + diff.removed {
            guard let role = role(event.trackID) else { continue }
            changedParts[event.tick / barTicks, default: []].insert(role)
        }
        let old = Self.chordSpans(before, spelling: spelling), new = Self.chordSpans(after, spelling: spelling)
        bars = range.map { range in
            range.map { index in
                let section = after.sections.first { $0.start <= index * barTicks && index * barTicks < $0.start + $0.length }
                    ?? before.sections.first { $0.start <= index * barTicks && index * barTicks < $0.start + $0.length }
                let parts = TrackRole.allCases.filter { changedParts[index]?.contains($0) == true }
                return Bar(index: index, section: section?.name ?? "", before: Self.chords(old, bar: index), after: Self.chords(new, bar: index), parts: parts)
            }
        } ?? []
        tempoBefore = before.bpm; tempoAfter = after.bpm
        keyBefore = before.keyName; keyAfter = after.keyName
        func form(_ project: Project) -> [String] { project.sections.map { "\($0.name)|\($0.length)" } }
        formChanged = form(before) != form(after)
        formAfter = after.sections.map(\.name)
        func sound(_ track: Track) -> Track { var track = track; track.clips = []; track.name = nil; track.color = nil; track.locked = nil; return track }
        soundChanged = before.tracks.map(sound) != after.tracks.map(sound) || before.masterFX != after.masterFX || before.master != after.master
    }

    public var changedBars: [Bar] { bars.filter(\.changed) }
    public var isEmpty: Bool { lines.isEmpty }

    /// The bars the strip shows: the whole scope when it is short, else only the changed ones.
    public func displayBars(limit: Int = 16) -> [Bar] {
        bars.count <= limit ? bars : Array(changedBars.prefix(limit))
    }

    /// "What changed", one short line each (localized from the AI table).
    public var lines: [String] {
        var result: [String] = []
        if tempoBefore != tempoAfter { result.append(AIStrings.t("Tempo %@ → %@ BPM", Self.number(tempoBefore), Self.number(tempoAfter))) }
        if keyBefore != keyAfter { result.append(AIStrings.t("Key %@ → %@", keyBefore, keyAfter)) }
        if formChanged { result.append(AIStrings.t("The form becomes %@", formAfter.joined(separator: " · "))) }
        let groups = Self.groups(changedBars)
        for group in groups.prefix(3) {
            let first = group[0].index + 1, last = group[group.count - 1].index + 1
            let label = first == last ? AIStrings.t("Bar %lld", Int64(first)) : AIStrings.t("Bars %lld–%lld", Int64(first), Int64(last))
            var transitions: [String] = []
            for bar in group where bar.chordsChanged {
                let line = (bar.before.isEmpty ? "—" : bar.before.joined(separator: " ")) + " → " + (bar.after.isEmpty ? "—" : bar.after.joined(separator: " "))
                if transitions.last != line, !transitions.contains(line) { transitions.append(line) }
            }
            var details: [String] = []
            if !transitions.isEmpty { details.append(transitions.prefix(3).joined(separator: ", ") + (transitions.count > 3 ? " …" : "")) }
            let parts = TrackRole.allCases.filter { role in role != .harmony && group.contains { $0.parts.contains(role) } }
            if !parts.isEmpty { details.append(AIStrings.t("changes in %@", parts.map(Self.partName).joined(separator: ", "))) }
            else if transitions.isEmpty { details.append(AIStrings.t("changes in %@", Self.partName(.harmony))) }
            result.append(label + ": " + details.joined(separator: "; "))
        }
        if groups.count > 3 {
            let rest = groups.dropFirst(3).reduce(0) { $0 + $1.count }
            result.append(AIStrings.t("And %lld more bars", Int64(rest)))
        }
        if result.isEmpty, soundChanged { result.append(AIStrings.t("The sound or the mix changes")) }
        return result
    }

    /// The first line, for a short header.
    public var headline: String { lines.first ?? AIStrings.t("Nothing you can hear changes") }

    /// Said after Apply: what changed and that one Undo brings it back.
    public var applied: String {
        let shown = lines.prefix(2).joined(separator: "; ")
        return shown.isEmpty ? AIStrings.t("Applied. One Undo brings it back.") : AIStrings.t("What changed: %@. One Undo brings it back.", shown)
    }

    public static func partName(_ role: TrackRole) -> String {
        switch role {
        case .harmony: AIStrings.t("chords")
        case .drums: AIStrings.t("drums")
        case .bass: AIStrings.t("bass")
        case .melody: AIStrings.t("melody")
        }
    }

    static func number(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }

    /// Runs of consecutive changed bars.
    static func groups(_ bars: [Bar]) -> [[Bar]] {
        var groups: [[Bar]] = []
        for bar in bars {
            if let last = groups.last?.last, last.index + 1 == bar.index { groups[groups.count - 1].append(bar) } else { groups.append([bar]) }
        }
        return groups
    }

    struct Span: Equatable { let start: Int, end: Int, symbol: String }

    /// Every chord of the song with its song ticks.
    static func chordSpans(_ project: Project, spelling: PitchSpelling) -> [Span] {
        project.sections.flatMap { section in
            Arrangement.harmony(project, section: section).map { event in
                Span(start: section.start + event.tick, end: section.start + event.tick + event.duration,
                     symbol: MusicalNotation.chordSymbol(event.chord, keyRoot: project.keyRoot, minor: project.minor, spelling: spelling))
            }
        }
    }

    /// The chords sounding in a bar, in order, without repeats in a row.
    static func chords(_ spans: [Span], bar: Int) -> [String] {
        let start = bar * barTicks, end = start + barTicks
        var result: [String] = []
        for span in spans where span.start < end && span.end > start {
            if result.last != span.symbol { result.append(span.symbol) }
        }
        return result
    }
}

/// 66 · Capability honesty: the quick commands under the Assistant's field offer only what the
/// planner on this iPhone really does with the open song (an exact command, transpose, an edit
/// it parses, a song form it reads, a bar edit or mix words it makes without Claude).
public enum AssistantQuickCommands {
    /// Whether this iPhone answers `text` itself, without Claude.
    public static func worksOnThisIPhone(_ text: String, project: Project, selectedSectionID: UUID?) -> Bool {
        let route = AssistantRoute.route(text, project: project, selectedSectionID: selectedSectionID)
        switch route {
        case .command, .transpose, .localEdit, .offlineBuilder: return true
        case .composer: return false
        case .claudeMix:
            return MixWordsTask.offlinePlan(.init(text: text, project: project, language: "en")) != nil
        case .claudeEdit(let bars):
            if case .ready = BarEditPlanner.local(text, project: project, bars: bars) { return true }
            let input = BarEditTask.Input(project: project, bars: bars, text: text, language: "en")
            guard let plan = BarEditTask.offlinePlan(input), let result = try? BarEditTask.result(plan, input: input) else { return false }
            return SongEditDiff.audible(before: project, after: result.output.project)
        }
    }

    /// The examples offered for this song: only those this iPhone does.
    public static func examples(russian: Bool, project: Project, selectedSectionID: UUID?) -> [String] {
        QuerySuggestions.assistantExamples(russian: russian).filter { worksOnThisIPhone($0, project: project, selectedSectionID: selectedSectionID) }
    }
}
