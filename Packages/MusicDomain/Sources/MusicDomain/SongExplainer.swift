import Foundation

// MARK: - 57 · Explain my song

public enum ExplainLevel: String, CaseIterable, Sendable {
    /// Plain words for someone new to music.
    case simple
    /// Roman numerals and functions.
    case musician
}

public struct ExplainPlan: Codable, Equatable, Sendable {
    public struct Part: Codable, Equatable, Sendable {
        public var part: Int
        public var text: String
        public init(part: Int, text: String) { self.part = part; self.text = text }
    }
    public struct Moment: Codable, Equatable, Sendable {
        public var bar: Int
        public var text: String
        public init(bar: Int, text: String) { self.bar = bar; self.text = text }
    }
    public struct Suggestion: Codable, Equatable, Sendable {
        public var text: String
        public var action: SongAction
        public init(text: String, action: SongAction) { self.text = text; self.action = action }
    }
    public var summary: String
    public var parts: [Part]
    public var moments: [Moment]
    public var suggestions: [Suggestion]
    public init(summary: String, parts: [Part], moments: [Moment], suggestions: [Suggestion]) {
        self.summary = summary; self.parts = parts; self.moments = moments; self.suggestions = suggestions
    }
}

public struct SongExplanation: Sendable {
    public struct Part: Equatable, Sendable, Identifiable {
        /// Part index from 0.
        public var id: Int
        public var name: String
        public var text: String
    }
    public struct Moment: Equatable, Sendable, Identifiable {
        public var id: Int { bar * 1000 + order }
        /// Song bar from 1.
        public var bar: Int
        /// The part the bar is in (index from 0).
        public var part: Int
        public var text: String
        var order: Int
    }
    public struct Suggestion: Sendable, Identifiable {
        public var id: Int
        public var text: String
        public var action: SongAction
        /// What the action does, one line.
        public var row: String
        /// The song with this suggestion applied, to listen to.
        public var candidate: Project
    }
    public var summary: String
    public var parts: [Part]
    public var moments: [Moment]
    public var suggestions: [Suggestion]
}

/// The song explained by rules on this iPhone: roman numerals per part, the form, the energy
/// arc, borrowed chords and a few things to try (the same plan Claude writes).
public enum SongExplainer {
    static func t(_ key: String, _ args: CVarArg...) -> String { String(format: NSLocalizedString(key, comment: "Explain song"), arguments: args) }

    /// Roman numerals of a part, repeats folded ("i–VI–III–VII").
    public static func numerals(_ project: Project, part index: Int) -> String {
        guard project.sections.indices.contains(index) else { return "" }
        let degrees = BackingEditor.chordSlots(project, sectionID: project.sections[index].id).map { HarmonyExplainer.degree(of: $0.chord, keyRoot: project.keyRoot, minor: project.minor) }
        var folded: [String] = []
        for degree in degrees where folded.last != degree { folded.append(degree) }
        return folded.prefix(8).joined(separator: "–")
    }

    /// Chords outside the song's key or scale, with the song bar (from 1) they start in.
    public static func borrowed(_ project: Project) -> [(bar: Int, chord: Chord)] {
        var result: [(bar: Int, chord: Chord)] = []
        for section in project.sections {
            for event in Arrangement.harmony(project, section: section) where !ScaleFit.contains(event.chord, in: project) {
                if !result.contains(where: { $0.chord.symbol == event.chord.symbol }) { result.append(((section.start + event.tick) / barTicks + 1, event.chord)) }
            }
        }
        return result
    }

    public static func offline(_ project: Project, level: ExplainLevel = .musician) -> ExplainPlan {
        let report = FormAnalysis.analyze(project)
        let outside = borrowed(project)
        var parts: [ExplainPlan.Part] = []
        for (index, section) in project.sections.enumerated() {
            let slots = BackingEditor.chordSlots(project, sectionID: section.id)
            guard let first = slots.first else { parts.append(.init(part: index + 1, text: t("No chords yet."))); continue }
            var folded: [String] = []
            for slot in slots where folded.last != slot.chord.symbol { folded.append(slot.chord.symbol) }
            let sentence = NSLocalizedString(HarmonyExplainer.explain(first.chord, previous: nil, keyRoot: project.keyRoot, minor: project.minor).sentences[0], comment: "Harmony explanation")
            let feel = report.energy[index] >= 4 ? t("Full and busy.") : report.energy[index] <= 2 ? t("Quiet and open.") : t("Steady.")
            var text: String
            switch level {
            case .musician:
                text = numerals(project, part: index) + " · " + folded.prefix(8).joined(separator: " ") + ". " + sentence
                text += " " + t("Energy %d of 5, %@.", report.energy[index], NSLocalizedString((section.backing?.resolvedTexture ?? .sustain).title, comment: "Texture").lowercased())
            case .simple:
                text = sentence + " " + feel
            }
            let here = outside.filter { $0.bar - 1 >= section.start / barTicks && $0.bar - 1 < (section.start + section.length) / barTicks }
            if !here.isEmpty { text += " " + t("Borrowed colour: %@.", here.map(\.chord.symbol).joined(separator: " ")) }
            parts.append(.init(part: index + 1, text: text))
        }
        // Summary: key, tempo, form, energy arc, borrowed chords.
        let form = project.sections.prefix(8).map(\.name).joined(separator: " – ")
        var summary = t("%@ at %d BPM: %@, %d bars.", project.scaleName, Int(project.bpm.rounded()), form, project.length / barTicks)
        if let chorus = report.roles.firstIndex(of: "chorus"), chorus > 0, report.energy[chorus] > report.energy[0] { summary += " " + t("The energy rises into the chorus.") }
        else if Set(report.energy).count == 1 { summary += " " + t("The energy stays level.") }
        else { summary += " " + t("The energy moves between parts.") }
        if !outside.isEmpty { summary += " " + t("%d chords come from outside the key.", outside.count) }
        // Moments.
        var moments: [ExplainPlan.Moment] = []
        if let first = outside.first { moments.append(.init(bar: first.bar, text: t("Bar %d: %@ comes from outside the key, a surprise for the ear.", first.bar, first.chord.symbol))) }
        if let chorus = report.roles.firstIndex(of: "chorus") { moments.append(.init(bar: project.sections[chorus].start / barTicks + 1, text: t("Bar %d: the first chorus.", project.sections[chorus].start / barTicks + 1))) }
        for index in project.sections.indices.dropFirst() {
            let bar = project.sections[index].start / barTicks + 1
            let step = report.energy[index] - report.energy[index - 1]
            if step >= 2 { moments.append(.init(bar: bar, text: t("Bar %d: the energy jumps into %@.", bar, project.sections[index].name))) }
            if step <= -2 { moments.append(.init(bar: bar, text: t("Bar %d: %@ lets the song breathe.", bar, project.sections[index].name))) }
        }
        for (index, section) in project.sections.enumerated() where index + 1 < project.sections.count {
            guard let transition = section.transition else { continue }
            let bar = (section.start + section.length) / barTicks
            moments.append(.init(bar: bar, text: t("Bar %d: %@ leads into %@.", bar, FormAnalysis.localizedSummary(transition), project.sections[index + 1].name)))
        }
        moments.sort { $0.bar < $1.bar }
        let suggestions = report.findings.compactMap { finding -> ExplainPlan.Suggestion? in
            guard let action = finding.actions.first else { return nil }
            return .init(text: finding.text, action: action)
        }
        return ExplainPlan(summary: summary, parts: parts, moments: Array(moments.prefix(6)), suggestions: Array(suggestions.prefix(3)))
    }

    /// Checks a plan against the song and builds what the screen shows.
    public static func explanation(_ plan: ExplainPlan, project: Project) throws -> (SongExplanation, [String]) {
        try project.validate()
        var repairs: [String] = []
        let count = project.sections.count, bars = project.length / barTicks
        func clean(_ text: String, _ limit: Int) -> String { String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit)) }
        let summary = clean(plan.summary, 600)
        guard !summary.isEmpty else { throw ClaudeComposerError.invalidAnswer(NSLocalizedString("no summary", comment: "AI composer")) }
        var parts: [SongExplanation.Part] = []
        for item in plan.parts.prefix(maximumSections) {
            guard (1...count).contains(item.part) else { repairs.append(String(format: NSLocalizedString("A note about part %d was left out: the song has %d parts.", comment: "AI repair"), item.part, count)); continue }
            let text = clean(item.text, 500)
            guard !text.isEmpty, !parts.contains(where: { $0.id == item.part - 1 }) else { continue }
            parts.append(.init(id: item.part - 1, name: project.sections[item.part - 1].name, text: text))
        }
        parts.sort { $0.id < $1.id }
        var moments: [SongExplanation.Moment] = []
        for (order, item) in plan.moments.prefix(8).enumerated() {
            guard (1...bars).contains(item.bar) else { repairs.append(String(format: NSLocalizedString("A moment at bar %d was left out: the song has %d bars.", comment: "AI repair"), item.bar, bars)); continue }
            let text = clean(item.text, 300)
            guard !text.isEmpty else { continue }
            let tick = (item.bar - 1) * barTicks
            let part = project.sections.firstIndex { $0.start <= tick && tick < $0.start + $0.length } ?? 0
            moments.append(.init(bar: item.bar, part: part, text: text, order: order))
        }
        moments.sort { $0.bar == $1.bar ? $0.order < $1.order : $0.bar < $1.bar }
        var suggestions: [SongExplanation.Suggestion] = []
        for item in plan.suggestions.prefix(4) {
            if let problem = FormAnalysis.check(item.action, in: project) { repairs.append(problem); continue }
            var candidate = project
            guard (try? SongActionResolver.apply(item.action, to: &candidate)) != nil else { continue }
            let text = clean(item.text, 300)
            suggestions.append(.init(id: suggestions.count, text: text.isEmpty ? item.action.describe(in: project) : text, action: item.action,
                                     row: item.action.describe(in: project), candidate: candidate))
        }
        return (SongExplanation(summary: summary, parts: parts, moments: moments, suggestions: suggestions), repairs)
    }
}

public enum ExplainTask: ClaudeTask {
    public struct Input: Sendable {
        public var project: Project
        public var level: ExplainLevel
        public var language: String
        public var style: String?
        public var variation: Int
        public init(project: Project, level: ExplainLevel, language: String, style: String? = nil, variation: Int = 0) {
            self.project = project; self.level = level; self.language = language; self.style = style; self.variation = variation
        }
    }
    public typealias Plan = ExplainPlan
    public typealias Output = SongExplanation

    public static let profile = ClaudeTaskProfile(id: "explain", tier: .heavy, maxTokens: 4000, scopes: [.music], deeper: true)

    public static let instructions = """
    TASK: EXPLAIN THE SONG
    Explain the musician's own song to them: why it sounds the way it does and what they could try.
    - summary: two or three sentences: key or scale, form, the energy arc, what makes it distinctive.
    - parts: one entry per part (part from 1): the harmony (roman numerals for a musician, plain words for a \
    beginner), its function in the song, the texture and energy.
    - moments: up to 6 song bars (from 1) where something happens (a borrowed chord, a lift, a drop, a transition).
    - suggestions: up to 3 concrete ideas, each with one song action that does it.
    - Use the measurements given; never invent chords that are not in the song. Be warm and specific.
    """

    public static var schema: JSONValue {
        Schema.object([
            "summary": Schema.string("Two or three sentences in the musician's language"),
            "parts": Schema.array(Schema.object(["part": Schema.int("Part from 1"), "text": Schema.string()])),
            "moments": Schema.array(Schema.object(["bar": Schema.int("Song bar from 1"), "text": Schema.string()])),
            "suggestions": Schema.array(Schema.object(["text": Schema.string(), "action": SongAction.schema])),
        ])
    }

    public static func content(_ input: Input) throws -> [ClaudeContent] {
        let project = input.project
        let report = FormAnalysis.analyze(project)
        var lines = [ClaudePipeline.header(task: "explain the song", language: input.language, variation: input.variation)]
        lines.append(input.level == .simple ? "Level: plain words for a beginner; no roman numerals or jargon." : "Level: a musician; use roman numerals and harmonic functions.")
        lines.append("Song:\n" + SongDigest.text(project, focus: .song, detail: [.harmony, .backing]))
        lines.append("Measured on the iPhone (per part: roles, roman numerals, energy 1–5):")
        for index in project.sections.indices {
            lines.append("\(index + 1). \(report.roles[index]); \(SongExplainer.numerals(project, part: index)); energy \(report.energy[index])")
        }
        let outside = SongExplainer.borrowed(project)
        if !outside.isEmpty { lines.append("Chords outside the key: " + outside.map { "\(ClaudeBacking.symbol($0.chord)) (bar \($0.bar))" }.joined(separator: ", ")) }
        if let style = input.style, !style.isEmpty { lines.append("Musician usually: " + style) }
        return [.text(lines.joined(separator: "\n"))]
    }

    public static func offlinePlan(_ input: Input) -> ExplainPlan? { SongExplainer.offline(input.project, level: input.level) }

    public static func fixturePlan(_ input: Input) -> ExplainPlan {
        var plan = SongExplainer.offline(input.project, level: input.level)
        plan.summary = "Fixture: " + plan.summary
        if plan.suggestions.isEmpty, input.project.sections.count < maximumSections { plan.suggestions = [.init(text: "Fixture: end with a calm outro.", action: SongAction(kind: "addOutro"))] }
        return plan
    }

    public static func result(_ plan: ExplainPlan, input: Input) throws -> ClaudeTaskResult<SongExplanation> {
        let (explanation, repairs) = try SongExplainer.explanation(plan, project: input.project)
        return ClaudeTaskResult(output: explanation, explanation: explanation.summary, repairs: repairs, baseRevision: input.project.revision)
    }
}
