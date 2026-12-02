import Foundation
import MusicDomain

/// 57 · What the musician allowed to be sent to Claude, by kind. Version 1 (build 56) allowed
/// music only; it carries over.
enum AIConsent {
    static let key = "ai.claude.consent.v2"
    static let legacyKey = "ai.claude.consent.v1"

    static func granted(_ defaults: UserDefaults = .standard) -> ClaudeDataScope {
        if defaults.object(forKey: key) != nil { return ClaudeDataScope(rawValue: defaults.integer(forKey: key)) }
        return defaults.bool(forKey: legacyKey) ? .music : []
    }
    static func grant(_ scope: ClaudeDataScope, _ defaults: UserDefaults = .standard) {
        defaults.set(granted(defaults).union(scope).rawValue, forKey: key)
        if scope.contains(.music) { defaults.set(true, forKey: legacyKey) }
    }
    static func withdraw(_ defaults: UserDefaults = .standard) {
        defaults.set(0, forKey: key)
        defaults.set(false, forKey: legacyKey)
    }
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

    static func run<T: ClaudeTask>(_ task: T.Type, input: T.Input, settings: ClaudeSettings, defaults: UserDefaults = .standard) async throws -> ClaudeOutcome<T.Output> {
        if fixture {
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
