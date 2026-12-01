// La Grilla AI proxy: the app sends a Messages request; this Worker checks the
// access code, the daily limit and the request shape, adds the API key and calls
// Claude. The key never leaves the server.
import Anthropic from "@anthropic-ai/sdk";
import { checkRequest } from "./policy.js";

const CORS = {
  "access-control-allow-origin": "*",
  "access-control-allow-headers": "content-type, x-lagrilla-code",
  "access-control-allow-methods": "POST, OPTIONS",
};

function reply(status, body) {
  return new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json", ...CORS } });
}

function fail(status, type, message) {
  return reply(status, { type: "error", error: { type, message } });
}

async function countToday(env, code) {
  if (!env.USAGE) return { allowed: true };
  const limit = Number(env.DAILY_LIMIT || "50");
  const key = `${code}:${new Date().toISOString().slice(0, 10)}`;
  const used = Number((await env.USAGE.get(key)) || "0");
  if (used >= limit) return { allowed: false, used, limit };
  await env.USAGE.put(key, String(used + 1), { expirationTtl: 60 * 60 * 48 });
  return { allowed: true, used: used + 1, limit };
}

export default {
  async fetch(request, env) {
    if (request.method === "OPTIONS") return new Response(null, { headers: CORS });
    const url = new URL(request.url);
    if (request.method === "GET" && url.pathname === "/health") return reply(200, { ok: true, key: Boolean(env.ANTHROPIC_API_KEY) });
    if (request.method !== "POST" || url.pathname !== "/v1/messages") return fail(404, "not_found_error", "POST /v1/messages");

    const codes = String(env.ACCESS_CODES || "").split(",").map((c) => c.trim()).filter(Boolean);
    const code = request.headers.get("x-lagrilla-code") || "";
    if (!codes.length || !codes.includes(code)) return fail(401, "authentication_error", "Unknown access code");
    if (!env.ANTHROPIC_API_KEY) return fail(503, "api_error", "The server has no Claude API key yet");

    let body;
    try { body = await request.json(); } catch { return fail(400, "invalid_request_error", "Body is not JSON"); }
    const allowed = String(env.ALLOWED_MODELS || "").split(",").map((m) => m.trim()).filter(Boolean);
    const checked = checkRequest(body, allowed);
    if (checked.error) return fail(400, "invalid_request_error", checked.error);

    const quota = await countToday(env, code);
    if (!quota.allowed) return fail(429, "rate_limit_error", `Daily limit of ${quota.limit} generations reached`);

    const client = new Anthropic({ apiKey: env.ANTHROPIC_API_KEY });
    try {
      const message = await client.beta.messages.create({ ...checked.params, betas: ["server-side-fallback-2026-07-01"] });
      return reply(200, message);
    } catch (error) {
      if (error instanceof Anthropic.APIError) {
        return fail(error.status || 502, error.error?.error?.type || "api_error", error.message);
      }
      return fail(502, "api_error", "Claude could not be reached");
    }
  },
};
