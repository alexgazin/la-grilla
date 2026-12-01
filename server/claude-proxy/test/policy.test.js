import { test } from "node:test";
import assert from "node:assert/strict";
import { checkRequest } from "../src/policy.js";

const models = ["claude-opus-5-5", "claude-haiku-5-5"];
const base = {
  model: "claude-opus-5-5",
  max_tokens: 4000,
  system: "You arrange backings.",
  messages: [{ role: "user", content: "Verse in D minor" }],
  output_config: { effort: "medium", format: { type: "json_schema", schema: { type: "object", properties: {}, additionalProperties: false } } },
};

test("a composer request passes and gets the default fallbacks", () => {
  const { params, error } = checkRequest(base, models);
  assert.equal(error, undefined);
  assert.equal(params.fallbacks, "default");
  assert.equal(params.output_config.format.type, "json_schema");
});

test("unknown models, huge answers and tools are refused", () => {
  assert.ok(checkRequest({ ...base, model: "claude-fable-5-2" }, models).error);
  assert.ok(checkRequest({ ...base, max_tokens: 64000 }, models).error);
  assert.ok(checkRequest({ ...base, messages: [{ role: "user", content: [{ type: "image", source: {} }] }] }, models).error);
  const { params } = checkRequest({ ...base, tools: [{ name: "x" }], mcp_servers: [{}] }, models);
  assert.equal(params.tools, undefined);
  assert.equal(params.mcp_servers, undefined);
});

test("effort is bounded and the format must be a JSON schema", () => {
  assert.ok(checkRequest({ ...base, output_config: { effort: "max" } }, models).error);
  assert.ok(checkRequest({ ...base, output_config: { format: { type: "text" } } }, models).error);
});
