// La Grilla AI proxy: the app sends a Messages request; this Worker checks the
// access code, the daily limits (requests and photos) and the request shape, adds the
// API key and calls Claude. The key never leaves the server.
import Anthropic from "@anthropic-ai/sdk";
import { checkRequest, countUsage, limits } from "./policy.js";
import { handleFal, falLimits } from "./fal.js";

const CORS = {
  "access-control-allow-origin": "*",
  "access-control-allow-headers": "content-type, x-lagrilla-code",
  "access-control-allow-methods": "GET, POST, OPTIONS",
};

function reply(status, body) {
  return new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json", ...CORS } });
}

function fail(status, type, message) {
  return reply(status, { type: "error", error: { type, message } });
}

export function parseCodes(text) {
  const codes = new Map();
  for (const entry of String(text || "").split(",").map((c) => c.trim()).filter(Boolean)) {
    const [code, limit] = entry.split(":");
    const parsed = Number(limit);
    codes.set(code, limit !== undefined && Number.isFinite(parsed) && parsed >= 0 ? parsed : undefined);
  }
  return codes;
}

// A tester's invite: messengers make https links tappable, not lagrilla:// ones. The page
// only hands the code to the app; it never says whether the code is valid.
function joinPage(code) {
  const safe = /^[A-Za-z0-9_-]{4,64}$/.test(code) ? code : "";
  const open = safe ? `lagrilla://claude?code=${safe}` : "";
  const html = `<!doctype html><html lang="ru"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>La Grilla · Claude</title><style>body{margin:0;background:#0E0F12;color:#F3F5F0;font:17px -apple-system,system-ui,sans-serif;display:flex;min-height:100vh;align-items:center;justify-content:center}
main{max-width:420px;padding:32px 20px}h1{font-size:24px;margin:0 0 12px}p{color:#B8BCB4;line-height:1.45}a.b{display:block;text-align:center;background:#D8F780;color:#0E0F12;text-decoration:none;font-weight:600;padding:16px;border-radius:14px;margin:24px 0}
code{background:#1B1D22;padding:4px 8px;border-radius:6px;color:#F3F5F0}</style></head><body><main>
<h1>Тестовый доступ к Claude</h1>
${safe ? `<p>Нажмите кнопку на iPhone с установленной La Grilla — Claude включится без своего ключа.</p><a class="b" href="${open}">Открыть в La Grilla</a>
<p>Если кнопка не сработала: Настройки › Claude › «Сервер La Grilla», код доступа <code>${safe}</code>.</p>` : `<p>В ссылке нет кода доступа. Попросите новую ссылку.</p>`}
<p>Запросы идут через сервер La Grilla и не сохраняются. Звук уходит только по кнопке «Студийная версия» и только после вашего согласия; голос не отправляется.</p></main></body></html>`;
  return new Response(html, { status: 200, headers: { "content-type": "text/html; charset=utf-8", "cache-control": "no-store", "x-robots-tag": "noindex" } });
}

export default {
  async fetch(request, env) {
    if (request.method === "OPTIONS") return new Response(null, { headers: CORS });
    const url = new URL(request.url);
    if (request.method === "GET" && url.pathname === "/health") return reply(200, { ok: true, key: Boolean(env.ANTHROPIC_API_KEY), studio: Boolean(env.FAL_KEY) });
    if (request.method === "GET" && url.pathname === "/join") return joinPage(url.searchParams.get("code") || "");
    if (url.pathname.startsWith("/fal/")) {
      const codes = parseCodes(env.ACCESS_CODES);
      const code = request.headers.get("x-lagrilla-code") || "";
      if (!codes.size || !codes.has(code)) return fail(401, "authentication_error", "Unknown access code");
      const day = new Date().toISOString().slice(0, 10);
      const studio = falLimits(env);
      const count = async () => {
        const total = await countUsage(env.USAGE, "_studio", day, { dailyLimit: studio.globalLimit, imageLimit: Infinity });
        if (!total.allowed) return fail(429, "rate_limit_error", "Today's studio budget is used up");
        const quota = await countUsage(env.USAGE, `${code}:studio`, day, { dailyLimit: studio.dailyLimit, imageLimit: Infinity });
        if (!quota.allowed) return fail(429, "rate_limit_error", `Daily limit of ${quota.limit} studio takes reached`);
        return null;
      };
      return handleFal({ request, url, env, count, reply, fail });
    }
    if (request.method !== "POST" || url.pathname !== "/v1/messages") return fail(404, "not_found_error", "POST /v1/messages");

    // ACCESS_CODES: "code" or "code:dailyLimit", comma-separated. A per-code limit overrides DAILY_LIMIT.
    const codes = parseCodes(env.ACCESS_CODES);
    const code = request.headers.get("x-lagrilla-code") || "";
    if (!codes.size || !codes.has(code)) return fail(401, "authentication_error", "Unknown access code");
    if (!env.ANTHROPIC_API_KEY) return fail(503, "api_error", "The server has no Claude API key yet");

    let body;
    try { body = await request.json(); } catch { return fail(400, "invalid_request_error", "Body is not JSON"); }
    const allowed = String(env.ALLOWED_MODELS || "").split(",").map((m) => m.trim()).filter(Boolean);
    const checked = checkRequest(body, allowed);
    if (checked.error) return fail(400, "invalid_request_error", checked.error);

    const day = new Date().toISOString().slice(0, 10);
    const base = limits(env);
    const own = codes.get(code);
    const total = await countUsage(env.USAGE, "_all", day, { dailyLimit: base.globalLimit, imageLimit: Infinity });
    if (!total.allowed) return fail(429, "rate_limit_error", "Today's test budget is used up");
    const quota = await countUsage(env.USAGE, code, day, { ...base, dailyLimit: own ?? base.dailyLimit, images: checked.images });
    if (!quota.allowed) {
      const what = quota.kind === "images" ? "photos" : "generations";
      return fail(429, "rate_limit_error", `Daily limit of ${quota.limit} ${what} reached`);
    }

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
