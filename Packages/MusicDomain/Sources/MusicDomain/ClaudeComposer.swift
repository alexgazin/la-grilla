import Foundation

/// 56 · The Claude model the AI composer asks for. The best model is the default; the cheaper ones
/// are there to compare quality and cost per generation.
public enum ClaudeModelChoice: String, CaseIterable, Codable, Identifiable, Sendable {
    case best = "claude-opus-5-5"
    case balanced = "claude-sonnet-5-5"
    case fast = "claude-haiku-5-5"

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .best: NSLocalizedString("Best (Opus)", comment: "AI model")
        case .balanced: NSLocalizedString("Balanced (Sonnet)", comment: "AI model")
        case .fast: NSLocalizedString("Fast and cheap (Haiku)", comment: "AI model")
        }
    }
    /// US dollars per million input and output tokens (first-party API prices).
    public var pricePerMillion: (input: Double, output: Double) {
        switch self {
        case .best: (4, 20)
        case .balanced: (2, 10)
        case .fast: (0.10, 0.50)
        }
    }
    public var effort: String { self == .fast ? "medium" : "low" }
    /// US dollars per million cached input tokens read back.
    public var cacheReadPerMillion: Double {
        switch self { case .best: 0.20; case .balanced: 0.10; case .fast: 0.01 }
    }
    /// Server-side refusal fallbacks exist for Opus and Sonnet, not Haiku.
    public var supportsFallbacks: Bool { self != .fast }
}

/// One Messages API request asking for JSON that matches a schema.
public enum ClaudeComposerRequest {
    public static let apiVersion = "2026-10-21"
    public static let fallbackBeta = "server-side-fallback-2026-07-01"

    public static func body(model: ClaudeModelChoice, system: String, user: String, schema: [String: Any], maxTokens: Int = 12000) throws -> Data {
        var body: [String: Any] = [
            "model": model.rawValue,
            "max_tokens": maxTokens,
            // The long, stable instructions are cached: repeat requests read them at a tenth of the price.
            // 66: the safety preamble first, as in every task's request.
            "system": [ClaudeSafety.block, ["type": "text", "text": system, "cache_control": ["type": "ephemeral"]]],
            "messages": [["role": "user", "content": user]],
            "output_config": ["effort": model.effort, "format": ["type": "json_schema", "schema": schema]],
        ]
        if model.supportsFallbacks { body["fallbacks"] = "default" }
        return try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }
}

public struct ClaudeUsage: Equatable, Sendable {
    /// Input tokens read normally (not from or into the cache).
    public var inputTokens: Int
    public var outputTokens: Int
    public var cacheReadTokens: Int
    /// Input tokens written to the cache (billed at 1.25×).
    public var cacheWriteTokens: Int = 0
    public var model: String

    /// Approximate cost in US dollars for this generation.
    public var dollars: Double {
        let choice = ClaudeModelChoice(rawValue: model) ?? .best
        let price = choice.pricePerMillion
        return (Double(inputTokens) * price.input + Double(cacheWriteTokens) * price.input * 1.25
                + Double(cacheReadTokens) * choice.cacheReadPerMillion + Double(outputTokens) * price.output) / 1_000_000
    }
}

public enum ClaudeComposerError: Error, Equatable, LocalizedError {
    case refused, truncated, noAnswer, invalidAnswer(String)
    public var errorDescription: String? {
        switch self {
        case .refused: NSLocalizedString("Claude declined this request. Try describing the music differently.", comment: "AI composer")
        case .truncated: NSLocalizedString("The answer was cut short. Try fewer sections.", comment: "AI composer")
        case .noAnswer: NSLocalizedString("Claude returned no plan. Try again.", comment: "AI composer")
        case .invalidAnswer(let reason): String(format: NSLocalizedString("The plan could not be used: %@", comment: "AI composer"), reason)
        }
    }
}

public enum ClaudeComposerResponse {
    /// The JSON text of the answer, and what it cost. Thinking and fallback blocks are skipped.
    public static func parse(_ data: Data) throws -> (json: Data, usage: ClaudeUsage) {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ClaudeComposerError.noAnswer }
        let stop = object["stop_reason"] as? String
        if stop == "refusal" { throw ClaudeComposerError.refused }
        if stop == "max_tokens" { throw ClaudeComposerError.truncated }
        let blocks = object["content"] as? [[String: Any]] ?? []
        guard let text = blocks.last(where: { $0["type"] as? String == "text" })?["text"] as? String,
              let json = text.data(using: .utf8), !text.isEmpty else { throw ClaudeComposerError.noAnswer }
        let usage = object["usage"] as? [String: Any] ?? [:]
        return (json, ClaudeUsage(inputTokens: usage["input_tokens"] as? Int ?? 0,
                                  outputTokens: usage["output_tokens"] as? Int ?? 0,
                                  cacheReadTokens: usage["cache_read_input_tokens"] as? Int ?? 0,
                                  cacheWriteTokens: usage["cache_creation_input_tokens"] as? Int ?? 0,
                                  model: object["model"] as? String ?? ClaudeModelChoice.best.rawValue))
    }

    /// The `error.message` of an API error body, if any.
    public static func errorMessage(_ data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let error = object["error"] as? [String: Any] else { return nil }
        return error["message"] as? String
    }
}
