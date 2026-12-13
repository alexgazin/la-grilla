// 70 · Studio take: the app's own render goes to ACE-Step 1.5 on fal.ai and comes back as a
// studio-sounding recording. The fal key stays here, like the Claude key. The app only ever:
//  1. asks for an upload slot (POST /fal/upload) and PUTs its audio to the signed CDN URL;
//  2. starts a job (POST /fal/studio, or POST /fal/loop for a short beat loop);
//  3. polls GET /fal/result/<id> until the audio URL comes back.
// Each start counts against the code's daily studio limit and a global one.

const BASE = "fal-ai/ace-step-1.5";
const KEY = /^[A-G](#|b)? (major|minor)$/;
const ID = /^[0-9a-f-]{16,64}$/;

export function falLimits(env) {
  const number = (value, fallback) => {
    const parsed = Number(value);
    return Number.isFinite(parsed) && parsed >= 0 ? parsed : fallback;
  };
  return {
    dailyLimit: number(env.FAL_DAILY_LIMIT ?? "30", 30),
    globalLimit: number(env.FAL_GLOBAL_DAILY_LIMIT ?? "300", 300),
  };
}

function text(value, max) {
  return typeof value === "string" && value.trim().length > 0 && value.length <= max ? value.trim() : null;
}

function common(body) {
  const prompt = text(body.prompt, 600);
  if (!prompt) return { error: "prompt must be 1 to 600 characters" };
  const params = { prompt, lyrics: "[Instrumental]", time_signature: "4" };
  if (body.bpm !== undefined) {
    const bpm = Number(body.bpm);
    if (!Number.isFinite(bpm) || bpm < 30 || bpm > 300) return { error: "bpm must be 30 to 300" };
    params.bpm = Math.round(bpm);
  }
  if (body.key_scale !== undefined) {
    if (typeof body.key_scale !== "string" || !KEY.test(body.key_scale)) return { error: "key_scale must look like \"G minor\"" };
    params.key_scale = body.key_scale;
  }
  if (body.seed !== undefined) {
    const seed = Number(body.seed);
    if (!Number.isInteger(seed) || seed < 0 || seed > 2 ** 31) return { error: "seed must be a whole number" };
    params.seed = seed;
  }
  return { params };
}

// The cover job only takes audio the app put on fal's own CDN.
export function checkStudio(body) {
  if (!body || typeof body !== "object") return { error: "Body must be an object" };
  const shared = common(body);
  if (shared.error) return shared;
  let source;
  try { source = new URL(String(body.source_audio_url || "")); } catch { return { error: "source_audio_url must be a fal upload" }; }
  if (source.protocol !== "https:" || !/(^|\.)fal\.media$/.test(source.hostname)) return { error: "source_audio_url must be a fal upload" };
  const strength = Number(body.cover_strength ?? 0.5);
  if (!Number.isFinite(strength) || strength < 0.2 || strength > 1) return { error: "cover_strength must be 0.2 to 1" };
  return { model: `${BASE}/cover`, params: { ...shared.params, source_audio_url: source.toString(), cover_strength: strength } };
}

export function checkLoop(body) {
  if (!body || typeof body !== "object") return { error: "Body must be an object" };
  const shared = common(body);
  if (shared.error) return shared;
  const duration = Number(body.duration ?? 20);
  if (!Number.isFinite(duration) || duration < 10 || duration > 30) return { error: "duration must be 10 to 30 seconds" };
  return { model: BASE, params: { ...shared.params, duration: Math.round(duration), thinking: false } };
}

export function checkUpload(body) {
  const type = body && typeof body.content_type === "string" ? body.content_type : "";
  if (!["audio/mp4", "audio/m4a", "audio/x-m4a", "audio/wav", "audio/x-wav", "audio/flac", "audio/aac"].includes(type)) {
    return { error: "content_type must be an audio type" };
  }
  const name = typeof body.file_name === "string" && /^[A-Za-z0-9._-]{1,80}$/.test(body.file_name) ? body.file_name : "song.m4a";
  return { params: { content_type: type, file_name: name } };
}

async function falCall(fetcher, key, url, payload) {
  const response = await fetcher(url, {
    method: payload === undefined ? "GET" : "POST",
    headers: { authorization: `Key ${key}`, "content-type": "application/json" },
    body: payload === undefined ? undefined : JSON.stringify(payload),
  });
  const body = await response.json().catch(() => ({}));
  return { status: response.status, body };
}

// The result of a finished job: the first audio URL (fal returns `audio` or `audios[]`).
export function audioURL(result) {
  if (result?.audio?.url) return result.audio.url;
  if (Array.isArray(result?.audios) && result.audios[0]?.url) return result.audios[0].url;
  return null;
}

// Routes under /fal/. `count` runs the daily limits; `fail`/`reply` build JSON responses.
export async function handleFal({ request, url, env, fetcher = fetch, count, reply, fail }) {
  if (!env.FAL_KEY) return fail(503, "api_error", "The server has no fal key yet");
  const key = env.FAL_KEY;

  if (request.method === "GET" && url.pathname.startsWith("/fal/result/")) {
    const id = url.pathname.slice("/fal/result/".length);
    if (!ID.test(id)) return fail(400, "invalid_request_error", "Unknown job");
    const status = await falCall(fetcher, key, `https://queue.fal.run/${BASE}/requests/${id}/status`);
    if (status.status >= 400) return fail(status.status === 404 ? 404 : 502, "api_error", "The job could not be read");
    if (status.body.status !== "COMPLETED") return reply(200, { status: "pending", position: status.body.queue_position ?? null });
    const result = await falCall(fetcher, key, `https://queue.fal.run/${BASE}/requests/${id}`);
    const audio = audioURL(result.body);
    if (result.status >= 400 || !audio) return reply(200, { status: "failed" });
    return reply(200, { status: "done", audio_url: audio, bpm: result.body.bpm ?? null, key_scale: result.body.key_scale ?? null });
  }

  if (request.method !== "POST") return fail(404, "not_found_error", "Unknown fal route");
  let body;
  try { body = await request.json(); } catch { return fail(400, "invalid_request_error", "Body is not JSON"); }

  if (url.pathname === "/fal/upload") {
    const checked = checkUpload(body);
    if (checked.error) return fail(400, "invalid_request_error", checked.error);
    const slot = await falCall(fetcher, key, "https://rest.alpha.fal.ai/storage/upload/initiate?storage_type=fal-cdn-v3", checked.params);
    if (slot.status >= 400 || !slot.body.upload_url) return fail(502, "api_error", "No upload slot");
    return reply(200, { upload_url: slot.body.upload_url, file_url: slot.body.file_url });
  }

  const checked = url.pathname === "/fal/studio" ? checkStudio(body) : url.pathname === "/fal/loop" ? checkLoop(body) : null;
  if (!checked) return fail(404, "not_found_error", "Unknown fal route");
  if (checked.error) return fail(400, "invalid_request_error", checked.error);
  const limited = await count();
  if (limited) return limited;
  const job = await falCall(fetcher, key, `https://queue.fal.run/${checked.model}`, checked.params);
  if (job.status === 403) return fail(402, "billing_error", "The studio balance is used up");
  if (job.status >= 400 || !job.body.request_id) return fail(502, "api_error", "The studio could not start");
  return reply(200, { id: job.body.request_id });
}
