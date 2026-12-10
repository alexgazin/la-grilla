import Foundation

/// 57 · The backing composer as a task of the shared AI layer.
public enum BackingTask: ClaudeTask {
    public struct Input: Sendable {
        public var brief: BackingBrief
        public var project: Project
        public var language: String
        public init(brief: BackingBrief, project: Project, language: String) { self.brief = brief; self.project = project; self.language = language }
    }
    public typealias Plan = BackingPlan
    public typealias Output = ClaudeBacking.Result

    public static let profile = ClaudeTaskProfile(id: "backing", tier: .heavy, maxTokens: 12000, scopes: [.music])
    public static var instructions: String { ClaudeBacking.instructions }
    public static var schema: JSONValue { ClaudeBacking.planSchema }

    public static func content(_ input: Input) throws -> [ClaudeContent] {
        let header = ClaudePipeline.header(task: "arrange a backing", language: input.language, variation: input.brief.variation)
        // 65: a new form's idea and what to change from the last songs, in the user turn (the
        // system blocks stay the same and cached).
        let form = StyleForms.promptLines(input.brief, project: input.project)
        return [.text(([header, ClaudeBacking.userMessage(input.brief, project: input.project)] + form).joined(separator: "\n"))]
    }

    public static func offlinePlan(_ input: Input) -> BackingPlan? { RulesBackingComposer.plan(input.brief, project: input.project) }

    public static func fixturePlan(_ input: Input) -> BackingPlan {
        var plan = RulesBackingComposer.plan(input.brief, project: input.project)
        plan.explanation = "Fixture: a calm handpan backing with a denser chorus."
        return plan
    }

    public static func result(_ plan: BackingPlan, input: Input) throws -> ClaudeTaskResult<ClaudeBacking.Result> {
        let result = try ClaudeBacking.candidate(plan, brief: input.brief, project: input.project)
        return ClaudeTaskResult(output: result, explanation: plan.explanation, repairs: result.repairs, baseRevision: input.project.revision)
    }
}
