import { test } from "node:test";
import assert from "node:assert/strict";
import { checkRequest, countUsage, limits } from "../src/policy.js";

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

// 57 · Photos (one image in the last user turn), cached system blocks and the daily photo limit.
const jpeg = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(60, 7)]).toString("base64");
const png = Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.alloc(60, 1)]).toString("base64");
const image = (data = jpeg, mediaType = "image/jpeg") => ({ type: "image", source: { type: "base64", media_type: mediaType, data } });
const cached = (text) => ({ type: "text", text, cache_control: { type: "ephemeral" } });
const photo = (...parts) => ({
  ...base,
  system: [cached("Primer"), cached("Read the chord chart.")],
  messages: [{ role: "user", content: parts }],
});

test("a photo request with cached system blocks passes and counts one image", () => {
  const { params, images, error } = checkRequest(photo(image(), { type: "text", text: "Song key: D minor" }), models);
  assert.equal(error, undefined);
  assert.equal(images, 1);
  assert.equal(params.system.length, 2);
  assert.deepEqual(params.system[0], { type: "text", text: "Primer", cache_control: { type: "ephemeral" } });
  assert.equal(params.messages[0].content[0].source.media_type, "image/jpeg");
  assert.equal(checkRequest(photo(image(png, "image/png")), models).images, 1);
  assert.equal(checkRequest(base, models).images, 0);
});

test("images must be one base64 JPEG or PNG whose bytes match, in the last user turn", () => {
  assert.match(checkRequest(photo(image(png, "image/jpeg")), models).error, /does not match/);
  assert.match(checkRequest(photo(image(jpeg, "image/png")), models).error, /does not match/);
  assert.match(checkRequest(photo(image(jpeg, "image/gif")), models).error, /jpeg or image\/png/);
  assert.match(checkRequest(photo({ type: "image", source: { type: "url", url: "https://example.com/a.jpg" } }), models).error, /base64/);
  assert.match(checkRequest(photo(image("not base64!!")), models).error, /base64/);
  assert.match(checkRequest(photo(image(), image()), models).error, /one image/);
  const earlier = { ...photo(image()), messages: [{ role: "user", content: [image()] }, { role: "assistant", content: "ok" }, { role: "user", content: "and?" }] };
  assert.match(checkRequest(earlier, models).error, /last user message/);
  const fromAssistant = { ...base, messages: [{ role: "user", content: "hi" }, { role: "assistant", content: [image()] }] };
  assert.match(checkRequest(fromAssistant, models).error, /last user message/);
  const huge = "/9j/" + "A".repeat(2_900_000);
  assert.match(checkRequest(photo(image(huge)), models).error, /too large/);
});

test("image data is not counted in the text cap, text still is", () => {
  const big = "/9j/" + "A".repeat(1_000_000);
  assert.equal(checkRequest(photo(image(big), { type: "text", text: "Read it" }), models).error, undefined);
  assert.match(checkRequest(photo(image(), { type: "text", text: "x".repeat(70000) }), models).error, /too long/);
});

test("system blocks: at most three text blocks, cache_control only ephemeral, extra keys dropped", () => {
  assert.match(checkRequest({ ...base, system: [cached("a"), cached("b"), cached("c"), cached("d")] }, models).error, /1–3/);
  assert.match(checkRequest({ ...base, system: [] }, models).error, /1–3/);
  assert.match(checkRequest({ ...base, system: [{ type: "image", text: "a" }] }, models).error, /text/);
  assert.match(checkRequest({ ...base, system: [{ type: "text", text: "a", cache_control: { type: "persistent" } }] }, models).error, /ephemeral/);
  assert.match(checkRequest({ ...base, system: [{ type: "text", text: "a", cache_control: { type: "ephemeral", ttl: "1h" } }] }, models).error, /ephemeral/);
  const { params } = checkRequest({ ...base, system: [{ type: "text", text: "a", citations: true }] }, models);
  assert.deepEqual(params.system, [{ type: "text", text: "a" }]);
  assert.equal(checkRequest({ ...base, system: 42 }, models).error, "system must be text");
});

function memoryStore() {
  const values = new Map();
  return { values, get: async (key) => values.get(key) ?? null, put: async (key, value) => { values.set(key, value); } };
}

test("the daily photo limit counts photos alongside the request limit", async () => {
  const store = memoryStore();
  const settings = { ...limits({}), images: 1 };
  assert.deepEqual(limits({}), { dailyLimit: 50, imageLimit: 20, globalLimit: 1000 });
  assert.deepEqual(limits({ DAILY_LIMIT: "5", DAILY_IMAGE_LIMIT: "2" }), { dailyLimit: 5, imageLimit: 2, globalLimit: 1000 });
  for (let index = 0; index < 20; index += 1) assert.equal((await countUsage(store, "code", "2026-12-01", settings)).allowed, true);
  const refused = await countUsage(store, "code", "2026-12-01", settings);
  assert.equal(refused.allowed, false);
  assert.equal(refused.kind, "images");
  assert.equal(store.values.get("code:2026-12-01"), "20", "A refused photo does not use a request");
  assert.equal((await countUsage(store, "code", "2026-12-01", { ...limits({}), images: 0 })).allowed, true, "Text requests still work");
  assert.equal((await countUsage(store, "code", "2026-12-02", settings)).allowed, true, "A new day starts again");
  const small = memoryStore();
  const tight = { dailyLimit: 1, imageLimit: 20, images: 0 };
  assert.equal((await countUsage(small, "c", "d", tight)).allowed, true);
  const second = await countUsage(small, "c", "d", tight);
  assert.equal(second.allowed, false);
  assert.equal(second.kind, "requests");
  assert.deepEqual(await countUsage(undefined, "c", "d", tight), { allowed: true });
});
