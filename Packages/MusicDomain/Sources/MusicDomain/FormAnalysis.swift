import Foundation

// MARK: - 57 · Arrangement doctor

/// A look at the song's form: the role of each part, how dense it is, how often its chords
/// change, what repeats, and findings with song actions that fix them (rules, on this iPhone).
public enum FormAnalysis {
    public enum Severity: String, Codable, CaseIterable, Sendable {
        case tip, worth, important
        /// English label; the app localizes it.
        public var title: String {
            switch self { case .tip: "Tip"; case .worth: "Worth a look"; case .important: "Important" }
        }
        var rank: Int { switch self { case .important: 0; case .worth: 1; case .tip: 2 } }
    }

    public struct Finding: Equatable, Sendable, Identifiable {
        public var id: String
        /// repeat, chorusFlat, sameEnergy, noLeadIn, noOutro, oneChord, clash, silent, busy, range, claude
        public var kind: String
        /// Part from 1 (0 = the whole song).
        public var part: Int
        /// Song bar from 1, where to look.
        public var bar: Int
        public var severity: Severity
        /// Localized text.
        public var text: String
        public var actions: [SongAction]
        public init(id: String, kind: String, part: Int, bar: Int, severity: Severity, text: String, actions: [SongAction]) {
            self.id = id; self.kind = kind; self.part = part; self.bar = bar; self.severity = severity; self.text = text; self.actions = actions
        }
    }

    public struct Report: Equatable, Sendable {
        /// intro, verse, chorus, bridge or outro per part.
        public var roles: [String]
        /// 1 (sparse) … 5 (full) per part.
        public var energy: [Int]
        /// Notes per bar per part.
        public var density: [Double]
        /// Chord changes per bar per part.
        public var changes: [Double]
        public var findings: [Finding]
    }

    public static func roleName(_ role: RulesBackingComposer.Role) -> String {
        switch role { case .intro: "intro"; case .verse: "verse"; case .chorus: "chorus"; case .bridge: "bridge"; case .outro: "outro" }
    }

    /// Energy 1–5 from notes per bar, one step down for a calm part and up for a dense one.
    public static func level(density: Double, energy: SectionEnergy) -> Int {
        let base = density < 4 ? 1 : density < 12 ? 2 : density < 24 ? 3 : density < 40 ? 4 : 5
        let shift = energy == .calm ? -1 : energy == .dense ? 1 : 0
        return min(5, max(1, base + shift))
    }

    /// The song-action name of a transition.
    static func value(_ transition: SectionTransition) -> String {
        if transition.fill == .riser { return "riser" }
        if transition.stop != nil { return "stop" }
        if transition.sweep == .down { return "sweep-down" }
        if transition.sweep == .up { return "sweep-up" }
        if transition.fill == nil, transition.swell == true { return "swell" }
        if transition.fill == nil, transition.pickup == true { return "pickup" }
        if transition.fill == .toms { return "toms" }
        return "fill-crash"
    }

    /// A transition's short label in the app's language ("Fill · Crash").
    public static func localizedSummary(_ transition: SectionTransition) -> String {
        transition.summary.components(separatedBy: " · ").map { NSLocalizedString($0, comment: "Transition") }.joined(separator: " · ")
    }

    /// Chords for a part's role from the key's (or scale's) chords: "Dm 4, Bb 4, F 4, C 4".
    static func progression(_ role: String, project: Project) -> String {
        let palette = project.scale != nil ? ScaleChords.strip(project) : SongFormBrief.diatonic(keyRoot: project.keyRoot, minor: project.minor)
        guard !palette.isEmpty else { return "" }
        return RulesBackingComposer.degrees(LyricsForm.role(role), minor: project.minor).map { ClaudeBacking.symbol(palette[$0 % palette.count]) + " 4" }.joined(separator: ", ")
    }

    static func t(_ key: String, _ args: CVarArg...) -> String { String(format: NSLocalizedString(key, comment: "Song check"), arguments: args) }

    public static func analyze(_ project: Project) -> Report {
        let notes = Compiler.written(project)
        let sections = project.sections
        var roles: [String] = [], energy: [Int] = [], density: [Double] = [], changes: [Double] = [], contents: [[String]] = []
        for section in sections {
            let bars = max(1, section.length / barTicks)
            let inside = notes.filter { $0.tick >= section.start && $0.tick < section.start + section.length }
            let perBar = Double(inside.count) / Double(bars)
            density.append(perBar)
            energy.append(inside.isEmpty ? 1 : level(density: perBar, energy: section.backing?.resolvedEnergy ?? .normal))
            let slots = BackingEditor.chordSlots(project, sectionID: section.id)
            let moves = zip(slots, slots.dropFirst()).filter { $0.0.chord != $0.1.chord }.count
            changes.append(Double(moves) / Double(bars))
            roles.append(roleName(RulesBackingComposer.role(of: section.name)))
            contents.append(inside.map { "\($0.tick - section.start)|\($0.duration)|\($0.pitch)|\($0.velocity)|\($0.track)|\($0.pad)" })
        }
        var findings: [Finding] = []
        func bars(_ index: Int) -> (first: Int, last: Int) { (sections[index].start / barTicks + 1, (sections[index].start + sections[index].length) / barTicks) }
        func add(_ kind: String, _ index: Int, _ severity: Severity, _ text: String, _ actions: [SongAction]) {
            let part = index + 1
            findings.append(Finding(id: "\(kind)-\(part)", kind: kind, part: part, bar: index >= 0 && index < sections.count ? bars(index).first : 1,
                                    severity: severity, text: text, actions: actions))
        }
        let harmonyFree = project.tracks.first?.locked != true
        // A part that plays exactly like another part with a different role.
        var repeated = Set<Int>()
        for i in sections.indices {
            guard !contents[i].isEmpty else { continue }
            guard let j = (0..<i).first(where: { roles[$0] != roles[i] && sections[$0].length == sections[i].length && contents[$0] == contents[i] }) else { continue }
            repeated.insert(i)
            var actions = [SongAction(kind: "setEnergy", part: i + 1, value: roles[i] == "chorus" || roles[i] == "verse" ? "dense" : "calm")]
            if i > 0, sections[i - 1].transition == nil { actions.append(SongAction(kind: "addTransition", part: i, value: roles[i] == "chorus" ? "fill-crash" : "toms")) }
            add("repeat", i, .worth, t("Bars %d–%d repeat bars %d–%d unchanged.", bars(i).first, bars(i).last, bars(j).first, bars(j).last), actions)
        }
        // A chorus that is not busier than the verse.
        if let chorus = roles.firstIndex(of: "chorus"), let verse = roles.firstIndex(of: "verse"), density[chorus] > 0, energy[chorus] <= energy[verse], !repeated.contains(chorus) {
            var actions: [SongAction] = []
            if sections[chorus].backing?.energy != .dense { actions.append(SongAction(kind: "setEnergy", part: chorus + 1, value: "dense")) }
            let texture = sections[chorus].backing?.resolvedTexture ?? .sustain
            if texture == .sustain || texture == .pad { actions.append(SongAction(kind: "setTexture", part: chorus + 1, value: "pulse")) }
            add("chorusFlat", chorus, .important, t("%@ is not busier than %@, so it doesn't lift.", sections[chorus].name, sections[verse].name), actions)
        }
        // Every part at the same energy.
        if sections.count >= 3, Set(energy).count == 1 {
            var actions: [SongAction] = []
            if sections[0].backing?.energy != .calm { actions.append(SongAction(kind: "setEnergy", part: 1, value: "calm")) }
            let peak = roles.firstIndex(of: "chorus") ?? sections.count / 2
            if peak != 0, sections[peak].backing?.energy != .dense { actions.append(SongAction(kind: "setEnergy", part: peak + 1, value: "dense")) }
            findings.append(Finding(id: "sameEnergy-0", kind: "sameEnergy", part: 0, bar: 1, severity: .worth, text: t("Every part has the same energy."), actions: actions))
        }
        // No lead-in into a chorus, or out of an intro.
        let advice = Dictionary(TransitionAdvisor.suggest(project).map { ($0.sectionID, $0.transition) }, uniquingKeysWith: { a, _ in a })
        for i in sections.indices.dropLast() where sections[i].transition == nil {
            guard let transition = advice[sections[i].id] else { continue }
            if roles[i + 1] == "chorus" {
                add("noLeadIn", i, .worth, t("No lead-in from %@ into %@.", sections[i].name, sections[i + 1].name), [SongAction(kind: "addTransition", part: i + 1, value: value(transition))])
            } else if roles[i] == "intro" {
                add("noLeadIn", i, .tip, t("%@ could rise into %@.", sections[i].name, sections[i + 1].name), [SongAction(kind: "addTransition", part: i + 1, value: value(transition))])
            }
        }
        // No ending.
        if sections.count >= 3, !roles.contains("outro"), project.length + 4 * barTicks <= ClaudeBacking.maxBars * barTicks, sections.count < maximumSections {
            findings.append(Finding(id: "noOutro-0", kind: "noOutro", part: 0, bar: project.length / barTicks, severity: .tip, text: t("The song stops without an ending."), actions: [SongAction(kind: "addOutro")]))
        }
        // The gentle checks of the song (clashes, silence, long chords, range).
        for item in ArrangementDoctor.check(project) {
            let tick = (item.bar - 1) * barTicks
            let index = sections.firstIndex { $0.start <= tick && tick < $0.start + $0.length } ?? 0
            let text = String(format: NSLocalizedString(item.message, comment: "Song check"), item.bar)
            switch item.kind {
            case .longWithoutChange:
                let value = progression(roles[index], project: project)
                add("oneChord", index, .worth, text, harmonyFree && !value.isEmpty ? [SongAction(kind: "setChords", part: index + 1, value: value)] : [])
            case .emptySection:
                var actions: [SongAction] = []
                let value = progression(roles[index], project: project)
                if harmonyFree && !value.isEmpty { actions.append(SongAction(kind: "setChords", part: index + 1, value: value)) }
                let genre = sections.compactMap { $0.backing?.rhythm }.compactMap(BeatPreset.preset).first?.genre ?? .pop
                if project.tracks[1].locked != true, let preset = RulesBackingComposer.rhythm(for: genre, bpm: project.bpm, kit: HandDrums.kit(of: project)) { actions.append(SongAction(kind: "setRhythm", part: index + 1, value: preset.id)) }
                add("silent", index, .important, text, actions)
            case .tooDense:
                add("busy", index, .worth, text, sections[index].backing?.energy == .calm ? [] : [SongAction(kind: "setEnergy", part: index + 1, value: "calm")])
            case .clashWithChord:
                findings.append(Finding(id: "clash-\(item.bar)", kind: "clash", part: index + 1, bar: item.bar, severity: .tip, text: text, actions: []))
            case .melodyOutOfRange:
                findings.append(Finding(id: "range-\(item.bar)", kind: "range", part: index + 1, bar: item.bar, severity: .tip, text: text, actions: []))
            }
        }
        findings.sort { $0.severity.rank == $1.severity.rank ? $0.bar < $1.bar : $0.severity.rank < $1.severity.rank }
        return Report(roles: roles, energy: energy, density: density, changes: changes, findings: findings)
    }

    /// Checks a fix against the song: nil when it doesn't apply (the reason is a repair line).
    static func check(_ action: SongAction, in project: Project) -> String? {
        guard SongAction.kinds.contains(action.kind) else { return String(format: NSLocalizedString("A fix of an unknown kind was left out: %@", comment: "AI repair"), action.kind) }
        var copy = project
        do { try SongActionResolver.apply(action, to: &copy); return nil }
        catch { return String(format: NSLocalizedString("A fix did not fit the song and was left out: %@", comment: "AI repair"), action.describe(in: project)) }
    }
}

// MARK: - 57 · The doctor with Claude

public struct DoctorPlan: Codable, Equatable, Sendable {
    public struct Energy: Codable, Equatable, Sendable {
        public var part: Int
        public var level: Int
        public init(part: Int, level: Int) { self.part = part; self.level = level }
    }
    public struct Finding: Codable, Equatable, Sendable {
        public var part: Int
        /// tip, worth or important.
        public var severity: String
        public var text: String
        public var actions: [SongAction]
        public init(part: Int, severity: String, text: String, actions: [SongAction]) { self.part = part; self.severity = severity; self.text = text; self.actions = actions }
    }
    public var verdict: String
    public var energy: [Energy]
    public var findings: [Finding]
    public init(verdict: String, energy: [Energy], findings: [Finding]) { self.verdict = verdict; self.energy = energy; self.findings = findings }
}

public struct DoctorResult: Sendable {
    public var verdict: String
    /// 1–5 per part.
    public var energy: [Int]
    public var findings: [FormAnalysis.Finding]
}

public enum DoctorTask: ClaudeTask {
    public struct Input: Sendable {
        public var project: Project
        public var language: String
        public var style: String?
        public var variation: Int
        public init(project: Project, language: String, style: String? = nil, variation: Int = 0) {
            self.project = project; self.language = language; self.style = style; self.variation = variation
        }
    }
    public typealias Plan = DoctorPlan
    public typealias Output = DoctorResult

    public static let profile = ClaudeTaskProfile(id: "doctor", tier: .heavy, maxTokens: 4000, scopes: [.music], deeper: true)

    public static let instructions = """
    TASK: A SECOND OPINION ON THE ARRANGEMENT
    Look at the song's form like a producer: does each part do its job, does the energy build and release, are \
    there lead-ins into the big parts, does it end, is anything stuck on one chord or the same as another part?
    - energy: one entry per part (part from 1), level 1 (sparse) to 5 (full), as the song is now.
    - findings: at most 6, most important first. severity: tip, worth or important. part 0 means the whole song. \
    text: one or two concrete sentences. actions: 0–3 song actions that fix it (from the SONG ACTIONS list).
    - Measurements from the app are given; trust them for what is in the song. Suggestions, not rules: if the song \
    works, say so and give fewer findings.
    - verdict: one sentence on the song as a whole.
    """

    public static var schema: JSONValue {
        Schema.object([
            "verdict": Schema.string("One sentence in the musician's language"),
            "energy": Schema.array(Schema.object(["part": Schema.int("Part from 1"), "level": Schema.int("1 to 5")])),
            "findings": Schema.array(Schema.object([
                "part": Schema.int("Part from 1, or 0 for the whole song"),
                "severity": Schema.oneOf(FormAnalysis.Severity.allCases.map(\.rawValue)),
                "text": Schema.string("One or two sentences"),
                "actions": Schema.array(SongAction.schema),
            ])),
        ])
    }

    public static func content(_ input: Input) throws -> [ClaudeContent] {
        let report = FormAnalysis.analyze(input.project)
        var lines = [ClaudePipeline.header(task: "a second opinion on the arrangement", language: input.language, variation: input.variation)]
        lines.append("Song:\n" + SongDigest.text(input.project, focus: .song, detail: [.harmony, .backing]))
        lines.append("Measured on the iPhone (per part: role, energy 1–5, notes per bar, chord changes per bar):")
        for index in input.project.sections.indices {
            lines.append("\(index + 1). \(report.roles[index]), energy \(report.energy[index]), \(Int(report.density[index].rounded())) notes/bar, \(String(format: "%.2f", report.changes[index])) changes/bar")
        }
        if !report.findings.isEmpty {
            lines.append("Rules found: " + report.findings.map { "\($0.kind) (part \($0.part))" }.joined(separator: "; "))
        }
        if let style = input.style, !style.isEmpty { lines.append("Musician usually: " + style) }
        return [.text(lines.joined(separator: "\n"))]
    }

    public static func offlinePlan(_ input: Input) -> DoctorPlan? {
        let report = FormAnalysis.analyze(input.project)
        let important = report.findings.filter { $0.severity != .tip }.count
        let verdict = report.findings.isEmpty ? NSLocalizedString("Nothing stands out. Nice.", comment: "Song check")
            : important == 0 ? NSLocalizedString("The form works; a few small ideas below.", comment: "Song check")
            : String(format: NSLocalizedString("%d things are worth a look.", comment: "Song check"), important)
        return DoctorPlan(verdict: verdict, energy: report.energy.enumerated().map { .init(part: $0.offset + 1, level: $0.element) },
                          findings: report.findings.map { .init(part: $0.part, severity: $0.severity.rawValue, text: $0.text, actions: $0.actions) })
    }

    public static func fixturePlan(_ input: Input) -> DoctorPlan {
        let count = input.project.sections.count
        var findings = [DoctorPlan.Finding(part: 0, severity: "worth", text: "Fixture: give the song a calm ending.", actions: [SongAction(kind: "addOutro")])]
        if count > 1 { findings.append(.init(part: 1, severity: "tip", text: "Fixture: lead into the next part with a fill.", actions: [SongAction(kind: "addTransition", part: 1, value: "fill-crash")])) }
        return DoctorPlan(verdict: "Fixture: a clear form; the ending can be stronger.", energy: (1...count).map { .init(part: $0, level: min(5, $0 + 1)) }, findings: findings)
    }

    public static func result(_ plan: DoctorPlan, input: Input) throws -> ClaudeTaskResult<DoctorResult> {
        try input.project.validate()
        let project = input.project, count = project.sections.count
        let local = FormAnalysis.analyze(project)
        var repairs: [String] = []
        var energy = local.energy, given = Set<Int>()
        for item in plan.energy {
            guard (1...count).contains(item.part) else { repairs.append(String(format: NSLocalizedString("Energy for part %d was left out: the song has %d parts.", comment: "AI repair"), item.part, count)); continue }
            let level = min(5, max(1, item.level))
            if level != item.level { repairs.append(String(format: NSLocalizedString("Energy %d was moved into 1–5.", comment: "AI repair"), item.level)) }
            energy[item.part - 1] = level; given.insert(item.part)
        }
        if given.count < count { repairs.append(NSLocalizedString("Energy for the parts Claude skipped was measured on this iPhone.", comment: "AI repair")) }
        var findings: [FormAnalysis.Finding] = []
        if plan.findings.count > 8 { repairs.append(NSLocalizedString("Only the first 8 findings were kept.", comment: "AI repair")) }
        for (number, item) in plan.findings.prefix(8).enumerated() {
            let text = String(item.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
            guard !text.isEmpty else { continue }
            guard (0...count).contains(item.part) else { repairs.append(String(format: NSLocalizedString("A finding about part %d was left out: the song has %d parts.", comment: "AI repair"), item.part, count)); continue }
            var severity = FormAnalysis.Severity(rawValue: item.severity) ?? .tip
            if FormAnalysis.Severity(rawValue: item.severity) == nil { repairs.append(String(format: NSLocalizedString("Unknown severity “%@” is shown as a tip.", comment: "AI repair"), item.severity)); severity = .tip }
            var actions: [SongAction] = []
            for action in item.actions.prefix(3) {
                if let problem = FormAnalysis.check(action, in: project) { repairs.append(problem) } else { actions.append(action) }
            }
            let bar = item.part > 0 ? project.sections[item.part - 1].start / barTicks + 1 : 1
            findings.append(FormAnalysis.Finding(id: "claude-\(number)", kind: "claude", part: item.part, bar: bar, severity: severity, text: text, actions: actions))
        }
        findings.sort { $0.severity.rank < $1.severity.rank }
        let verdict = String(plan.verdict.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
        return ClaudeTaskResult(output: DoctorResult(verdict: verdict, energy: energy, findings: findings), explanation: verdict, repairs: repairs, baseRevision: project.revision)
    }
}
