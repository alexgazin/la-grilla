// What the app may ask for: one of the allowed models, a bounded answer, text messages (and
// one photo in the last user turn) and a JSON output format. No tools, no server-side features.
const MAX_TOKENS = 16000;
const MAX_CHARS = 60000;
// One photo, re-encoded by the app (long edge ≤ 2000 px, ≤ 2 MB): about 2.8M base64 characters.
const MAX_IMAGE_CHARS = 2_900_000;
const MAX_SYSTEM_BLOCKS = 3;
const IMAGE_TYPES = {
  "image/jpeg": [0xff, 0xd8, 0xff],
  "image/png": [0x89, 0x50, 0x4e, 0x47],
};
const BASE64 = /^[A-Za-z0-9+/]+={0,2}$/;

function decodeHead(data) {
  // The first 8 base64 characters are the first 6 bytes.
  const text = atob(data.slice(0, 8));
  return Array.from(text, (character) => character.charCodeAt(0));
}

// A photo block: base64 only, JPEG or PNG, and the bytes must be what the type says.
function checkImage(part) {
  const source = part.source;
  if (!source || typeof source !== "object" || source.type !== "base64") return { error: "Images must be base64" };
  const magic = IMAGE_TYPES[source.media_type];
  if (!magic) return { error: "Images must be image/jpeg or image/png" };
  const data = source.data;
  if (typeof data !== "string" || data.length < 8 || data.length % 4 !== 0 || !BASE64.test(data)) return { error: "Image data must be base64" };
  if (data.length > MAX_IMAGE_CHARS) return { error: "The image is too large" };
  let head;
  try { head = decodeHead(data); } catch { return { error: "Image data must be base64" }; }
  if (!magic.every((byte, index) => head[index] === byte)) return { error: "The image does not match its media type" };
  return { block: { type: "image", source: { type: "base64", media_type: source.media_type, data } } };
}

// Text turns, and exactly one image at most, only in the last user message.
function checkMessages(messages) {
  const clean = [];
  let images = 0;
  for (const [index, message] of messages.entries()) {
    if (!message || (message.role !== "user" && message.role !== "assistant")) return { error: "Messages are user or assistant turns" };
    const parts = typeof message.content === "string" ? [{ type: "text", text: message.content }] : message.content;
    if (!Array.isArray(parts) || parts.length === 0) return { error: "Only text content is allowed" };
    const blocks = [];
    for (const part of parts) {
      if (part && part.type === "text" && typeof part.text === "string") { blocks.push({ type: "text", text: part.text }); continue; }
      if (part && part.type === "image") {
        const last = index === messages.length - 1 && message.role === "user";
        if (!last) return { error: "An image is allowed only in the last user message" };
        images += 1;
        if (images > 1) return { error: "Only one image per request" };
        const checked = checkImage(part);
        if (checked.error) return checked;
        blocks.push(checked.block);
        continue;
      }
      return { error: "Only text content is allowed" };
    }
    clean.push({ role: message.role, content: blocks });
  }
  return { messages: clean, images };
}

// System text, or up to three text blocks with an optional ephemeral cache mark.
function checkSystem(system) {
  if (system === undefined || typeof system === "string") return { system };
  if (!Array.isArray(system)) return { error: "system must be text" };
  if (system.length === 0 || system.length > MAX_SYSTEM_BLOCKS) return { error: `system takes 1–${MAX_SYSTEM_BLOCKS} text blocks` };
  const blocks = [];
  for (const block of system) {
    if (!block || block.type !== "text" || typeof block.text !== "string") return { error: "system blocks must be text" };
    const clean = { type: "text", text: block.text };
    if (block.cache_control !== undefined) {
      if (!block.cache_control || block.cache_control.type !== "ephemeral" || Object.keys(block.cache_control).length !== 1) {
        return { error: "cache_control must be {type: \"ephemeral\"}" };
      }
      clean.cache_control = { type: "ephemeral" };
    }
    blocks.push(clean);
  }
  return { system: blocks };
}

// The text the request carries, without image data (photos have their own cap).
function textLength(system, messages) {
  const withoutImages = messages.map((message) => ({
    role: message.role,
    content: message.content.map((part) => (part.type === "image" ? { type: "image" } : part)),
  }));
  return JSON.stringify({ system, messages: withoutImages }).length;
}

export function checkRequest(body, allowedModels) {
  if (!body || typeof body !== "object" || Array.isArray(body)) return { error: "Body must be an object" };
  const { model, max_tokens: maxTokens, system, messages, output_config: outputConfig, fallbacks } = body;
  if (!allowedModels.includes(model)) return { error: `Model must be one of: ${allowedModels.join(", ")}` };
  if (!Number.isInteger(maxTokens) || maxTokens < 1 || maxTokens > MAX_TOKENS) return { error: `max_tokens must be 1…${MAX_TOKENS}` };
  if (!Array.isArray(messages) || messages.length === 0 || messages.length > 8) return { error: "1–8 messages" };
  const checkedMessages = checkMessages(messages);
  if (checkedMessages.error) return { error: checkedMessages.error };
  const checkedSystem = checkSystem(system);
  if (checkedSystem.error) return { error: checkedSystem.error };
  if (textLength(checkedSystem.system, checkedMessages.messages) > MAX_CHARS) return { error: "Request is too long" };
  const params = { model, max_tokens: maxTokens, messages: checkedMessages.messages };
  if (checkedSystem.system !== undefined) params.system = checkedSystem.system;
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
  return { params, images: checkedMessages.images };
}

// Daily limits per access code: requests (DAILY_LIMIT, default 50) and photos
// (DAILY_IMAGE_LIMIT, default 20). `store` is a KV namespace (get/put); without one only
// the access codes protect the key.
export function limits(env) {
  const number = (value, fallback) => {
    const parsed = Number(value);
    return Number.isFinite(parsed) && parsed >= 0 ? parsed : fallback;
  };
  return {
    dailyLimit: number(env.DAILY_LIMIT ?? "50", 50),
    imageLimit: number(env.DAILY_IMAGE_LIMIT ?? "20", 20),
    // Every code together: a hard daily ceiling on the owner's spend (GLOBAL_DAILY_LIMIT).
    globalLimit: number(env.GLOBAL_DAILY_LIMIT ?? "1000", 1000),
  };
}

export async function countUsage(store, code, day, { dailyLimit, imageLimit, images = 0 }) {
  if (!store) return { allowed: true };
  const key = `${code}:${day}`;
  const imageKey = `${code}:images:${day}`;
  const used = Number((await store.get(key)) || "0");
  if (used >= dailyLimit) return { allowed: false, kind: "requests", used, limit: dailyLimit };
  let usedImages = 0;
  if (images > 0) {
    usedImages = Number((await store.get(imageKey)) || "0");
    if (usedImages + images > imageLimit) return { allowed: false, kind: "images", used: usedImages, limit: imageLimit };
  }
  const ttl = { expirationTtl: 60 * 60 * 48 };
  await store.put(key, String(used + 1), ttl);
  if (images > 0) await store.put(imageKey, String(usedImages + images), ttl);
  return { allowed: true, used: used + 1, limit: dailyLimit, images: usedImages + images, imageLimit };
}
