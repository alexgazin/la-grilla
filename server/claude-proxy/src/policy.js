// What the app may ask for: one of the allowed models, a bounded answer, plain
// text messages and a JSON output format. No tools, no server-side features.
const MAX_TOKENS = 16000;
const MAX_CHARS = 60000;

export function checkRequest(body, allowedModels) {
  if (!body || typeof body !== "object" || Array.isArray(body)) return { error: "Body must be an object" };
  const { model, max_tokens: maxTokens, system, messages, output_config: outputConfig, fallbacks } = body;
  if (!allowedModels.includes(model)) return { error: `Model must be one of: ${allowedModels.join(", ")}` };
  if (!Number.isInteger(maxTokens) || maxTokens < 1 || maxTokens > MAX_TOKENS) return { error: `max_tokens must be 1…${MAX_TOKENS}` };
  if (!Array.isArray(messages) || messages.length === 0 || messages.length > 8) return { error: "1–8 messages" };
  for (const message of messages) {
    if (!message || (message.role !== "user" && message.role !== "assistant")) return { error: "Messages are user or assistant turns" };
    const parts = typeof message.content === "string" ? [{ type: "text", text: message.content }] : message.content;
    if (!Array.isArray(parts) || parts.some((part) => !part || part.type !== "text" || typeof part.text !== "string")) {
      return { error: "Only text content is allowed" };
    }
  }
  if (JSON.stringify({ system, messages }).length > MAX_CHARS) return { error: "Request is too long" };
  if (system !== undefined && typeof system !== "string" && !Array.isArray(system)) return { error: "system must be text" };
  const params = { model, max_tokens: maxTokens, messages };
  if (system !== undefined) params.system = system;
  if (outputConfig !== undefined) {
    const { effort, format } = outputConfig || {};
    const config = {};
    if (effort !== undefined) {
      if (!["low", "medium", "high"].includes(effort)) return { error: "effort must be low, medium or high" };
      config.effort = effort;
    }
    if (format !== undefined) {
      if (!format || format.type !== "json_schema" || typeof format.schema !== "object") return { error: "format must be a json_schema" };
      config.format = { type: "json_schema", schema: format.schema };
    }
    params.output_config = config;
  }
  params.fallbacks = fallbacks === undefined ? "default" : fallbacks;
  if (params.fallbacks !== "default") return { error: "fallbacks must be \"default\"" };
  return { params };
}
