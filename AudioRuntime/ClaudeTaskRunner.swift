import Foundation
import MusicDomain

/// 57 · What the musician allowed to be sent to Claude, by kind. Version 1 (build 56) allowed
/// music only; it carries over.
enum AIConsent {
    static let key = "ai.claude.consent.v2"
    static let legacyKey = "ai.claude.consent.v1"

    /// 66 · UI tests of the consent sheet: `--ai-fixture-consent` starts with nothing allowed and makes
    /// canned answers ask for consent like real requests (other UI tests keep skipping it).
    static var fixtureAsks: Bool { ProcessInfo.processInfo.arguments.contains("--ai-fixture-consent") }
    /// Cleared once per launch under `--ai-fixture-consent` (thread-safe lazy initialisation).
    private static let fixtureFresh: Bool = {
        guard fixtureAsks else { return false }
        UserDefaults.standard.set(0, forKey: key)
        UserDefaults.standard.set(false, forKey: legacyKey)
        return true
    }()

    static func granted(_ defaults: UserDefaults = .standard) -> ClaudeDataScope {
        _ = fixtureFresh
        if defaults.object(forKey: key) != nil { return ClaudeDataScope(rawValue: defaults.integer(forKey: key)) }
        return defaults.bool(forKey: legacyKey) ? .music : []
    }
    static func grant(_ scope: ClaudeDataScope, _ defaults: UserDefaults = .standard) {
        defaults.set(granted(defaults).union(scope).rawValue, forKey: key)
        if scope.contains(.music) { defaults.set(true, forKey: legacyKey) }
    }
    static func withdraw(_ defaults: UserDefaults = .standard) {
        _ = fixtureFresh
        defaults.set(0, forKey: key)
        defaults.set(false, forKey: legacyKey)
    }
}

/// 66 · The Claude task on its way now, so the working card can say what Claude is doing for this
/// feature ("Claude is rewriting the chosen bars…") instead of "Processing…". Set by the runner
/// around the network request only; read by the card's timeline.
final class ClaudeActivity: @unchecked Sendable {
    static let shared = ClaudeActivity()
    struct Current: Sendable { let task: String; let started: Date; let token: UUID }
    private let lock = NSLock()
    private var value: Current?

    var current: Current? {
        lock.lock(); defer { lock.unlock() }
        return value
    }
    func begin(_ task: String) -> UUID {
        let token = UUID()
        lock.lock(); value = Current(task: task, started: Date(), token: token); lock.unlock()
        keepScreenOn()
        return token
    }
    func end(_ token: UUID) {
        lock.lock(); if value?.token == token { value = nil }; lock.unlock()
        keepScreenOn()
    }
    /// 84: the screen does not lock while somebody waits for an answer (a locked phone cuts the connection).
    private func keepScreenOn() { Task { @MainActor in ScreenAwake.hold(.claude, self.current != nil) } }
}

/// 57 · Requests and spend per day, kept on the device (Settings shows today and this month).
enum ClaudeLedger {
    static let key = "ai.ledger.v1"
    struct Day: Codable { var requests = 0; var dollars = 0.0; var cachedTokens = 0; var inputTokens = 0 }

    static func record(_ usage: ClaudeUsage, defaults: UserDefaults = .standard, date: Date = Date()) {
        var days = load(defaults)
        let id = dayID(date)
        var day = days[id] ?? Day()
        day.requests += 1; day.dollars += usage.dollars
        day.cachedTokens += usage.cacheReadTokens; day.inputTokens += usage.inputTokens + usage.cacheWriteTokens + usage.cacheReadTokens
        days[id] = day
        // Keep about three months.
        let keep = Set(days.keys.sorted().suffix(92))
        days = days.filter { keep.contains($0.key) }
        if let data = try? JSONEncoder().encode(days) { defaults.set(data, forKey: key) }
    }
    static func load(_ defaults: UserDefaults = .standard) -> [String: Day] {
        guard let data = defaults.data(forKey: key), let days = try? JSONDecoder().decode([String: Day].self, from: data) else { return [:] }
        return days
    }
    static func today(_ defaults: UserDefaults = .standard) -> Day { load(defaults)[dayID(Date())] ?? Day() }
    static func month(_ defaults: UserDefaults = .standard) -> Day {
        let prefix = String(dayID(Date()).prefix(7))
        return load(defaults).filter { $0.key.hasPrefix(prefix) }.values.reduce(into: Day()) { total, day in
            total.requests += day.requests; total.dollars += day.dollars; total.cachedTokens += day.cachedTokens; total.inputTokens += day.inputTokens
        }
    }
    static func dayID(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

enum ClaudeTaskError: Error, LocalizedError, Equatable {
    /// The task needs a kind of data the musician hasn't allowed yet.
    case consent(Int)
    case notConfigured
    case dailyCap
    var errorDescription: String? {
        switch self {
        case .consent: NSLocalizedString("Allow this kind of data to be sent first.", comment: "AI task")
        case .notConfigured: NSLocalizedString("Connect Claude in Settings › Claude, or use the version on this iPhone.", comment: "AI task")
        case .dailyCap: NSLocalizedString("Today's Claude spending cap is reached. Raise it in Settings › Claude or use the version on this iPhone.", comment: "AI task")
        }
    }
    var missingScope: ClaudeDataScope? { if case .consent(let raw) = self { ClaudeDataScope(rawValue: raw) } else { nil } }
}

/// Where a result came from, for the cost line.
enum ClaudeSource: Sendable, Equatable { case claude(ClaudeModelChoice), offline, fixture }

struct ClaudeOutcome<Output: Sendable>: Sendable {
    var source: ClaudeSource
    var usage: ClaudeUsage?
    var result: ClaudeTaskResult<Output>
}

/// 57 · Runs any AI task: consent, model choice, the request (or a canned answer in UI tests),
/// one retry when Claude is busy, decoding, and the spend ledger. Runs off the main thread.
enum ClaudeRunner {
    static var fixture: Bool { ProcessInfo.processInfo.arguments.contains("--ai-fixture") }
    static var fixtureFailure: String? {
        ProcessInfo.processInfo.arguments.first { $0.hasPrefix("--ai-fixture-fail=") }.map { String($0.dropFirst("--ai-fixture-fail=".count)) }
    }
    /// "Use my model for every task" (light tasks otherwise run on the fast model).
    static let everyTaskKey = "ai.claude.everyTask"
    /// Soft daily cap in dollars for the direct route (0 = none).
    static let dailyCapKey = "ai.claude.dailyCap"

    /// `canned`: answer from the task's fixture plan instead of the network (default: `--ai-fixture`;
    /// "Whole song" also takes `--claude-fixture` and 59's `--claude-stub`, `WholeSongClaude.fixture`).
    static func run<T: ClaudeTask>(_ task: T.Type, input: T.Input, settings: ClaudeSettings, defaults: UserDefaults = .standard, canned: Bool = fixture) async throws -> ClaudeOutcome<T.Output> {
        // 66: nothing goes to Claude before the musician allowed this kind of data (5.1.2(i)); the
        // consent UI tests ask the same of canned answers.
        if canned && AIConsent.fixtureAsks {
            let missing = T.profile.scopes.subtracting(AIConsent.granted(defaults))
            guard missing.isEmpty else { throw ClaudeTaskError.consent(missing.rawValue) }
        }
        if canned {
            if let failure = fixtureFailure {
                switch failure {
                case "offline": throw ClaudeConnectionError.offline
                case "refusal": throw ClaudeComposerError.refused
                default: throw ClaudeComposerError.invalidAnswer("fixture")
                }
            }
            let data = try ClaudePipeline.envelope(T.fixturePlan(input))
            let (result, usage) = try ClaudePipeline.decode(T.self, data: data, input: input)
            return ClaudeOutcome(source: .fixture, usage: usage, result: result)
        }
        let missing = T.profile.scopes.subtracting(AIConsent.granted(defaults))
        guard missing.isEmpty else { throw ClaudeTaskError.consent(missing.rawValue) }
        guard ClaudeTransport.isConfigured(settings) else { throw ClaudeTaskError.notConfigured }
        let cap = defaults.object(forKey: dailyCapKey) == nil ? 2.0 : defaults.double(forKey: dailyCapKey)
        // The spending cap is for the musician's own key; the server counts its own codes.
        if settings.effective.route == .direct, cap > 0, ClaudeLedger.today(defaults).dollars >= cap { throw ClaudeTaskError.dailyCap }
        let model = ClaudePipeline.model(for: T.profile, chosen: settings.model, everyTask: defaults.bool(forKey: everyTaskKey))
        let body = try ClaudePipeline.body(T.self, input: input, model: model)
        let activity = ClaudeActivity.shared.begin(T.profile.id)
        defer { ClaudeActivity.shared.end(activity) }
        let data: Data
        do { data = try await ClaudeTransport.send(body, settings: settings) }
        catch ClaudeConnectionError.overloaded {
            try await Task.sleep(for: .seconds(2))
            data = try await ClaudeTransport.send(body, settings: settings)
        }
        try Task.checkCancellation()
        let (result, usage) = try ClaudePipeline.decode(T.self, data: data, input: input)
        ClaudeLedger.record(usage, defaults: defaults)
        return ClaudeOutcome(source: .claude(model), usage: usage, result: result)
    }

    /// The rules-based version of a task, on this iPhone (nil when the task has none).
    static func offline<T: ClaudeTask>(_ task: T.Type, input: T.Input) throws -> ClaudeOutcome<T.Output>? {
        guard let plan = T.offlinePlan(input) else { return nil }
        return ClaudeOutcome(source: .offline, usage: nil, result: try T.result(plan, input: input))
    }

    /// The request language: Russian when the app runs in Russian.
    static var language: String { (Locale.preferredLanguages.first ?? "en").hasPrefix("ru") ? "ru" : "en" }
}

/// 60 · "Whole song" through the same runner and relay (built-in tester code, the musician's key or
/// their code; never a key in the repository). UI tests get canned answers with `--claude-fixture`
/// (or 59's `--claude-stub`, or `--ai-fixture`); `--claude-stub-fail=<lyrics|step-N>` makes the
/// step behind that row fail; `--network-fixture=offline` behaves as if there were no network.
enum WholeSongClaude {
    static var fixture: Bool { ClaudeRunner.fixture || Build60Launch.current.claudeFixture }
    static var offlineFixture: Bool { Build60Launch.current.offline }

    /// True when the fixture says this step fails ("lyrics", or "step-N": the step of row N).
    static func fixtureFails(_ step: WholeSongStep) -> Bool {
        guard fixture, let failure = Build60Launch.current.claudeFailure else { return false }
        if failure == "lyrics" { return step == .lyrics }
        guard failure.hasPrefix("step-"), let row = Int(failure.dropFirst(5)).flatMap(WholeSongRow.init(rawValue:)) else { return false }
        return row.step == step
    }

    /// Claude can be asked: connected (or canned) and not offline.
    static var connected: Bool { fixture || ClaudeAccess.ready }

    /// One Claude step of a whole song: the request through `ClaudeRunner` (consent, model, retry
    /// when busy, ledger), or the canned answer in UI tests. The answer is checked and repaired by
    /// the task's `result`.
    static func step(_ step: WholeSongStep, run: WholeSongRun, language: String) async throws -> (WholeSongDraft, ClaudeUsage?) {
        // Canned answers take a moment, as requests do, so UI tests see a step working and can stop it.
        if fixture { try await Task.sleep(for: .milliseconds(1200)) }
        if fixtureFails(step) { throw ClaudeConnectionError.offline }
        let settings = ClaudeSettings.load()
        let brief = run.brief
        switch step {
        case .plan:
            let outcome = try await ClaudeRunner.run(SongPlanTask.self, input: .init(brief: brief, language: language), settings: settings, canned: fixture)
            return (outcome.result.output, outcome.usage)
        case .melody:
            guard let draft = run.draft else { throw GeneratorError.emptyAnswer }
            let outcome = try await ClaudeRunner.run(GuideMelodyTask.self, input: .init(brief: brief, draft: draft, language: language), settings: settings, canned: fixture)
            return (outcome.result.output, outcome.usage)
        case .lyrics:
            guard let draft = run.draft else { throw GeneratorError.emptyAnswer }
            let outcome = try await ClaudeRunner.run(LyricsDraftTask.self, input: .init(brief: brief, draft: draft, language: language), settings: settings, canned: fixture)
            return (outcome.result.output, outcome.usage)
        case .sound, .guide:
            throw GeneratorError.emptyAnswer
        }
    }
}
