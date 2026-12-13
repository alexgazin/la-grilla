import { test } from "node:test";
import assert from "node:assert/strict";
import { checkStudio, checkLoop, checkUpload, audioURL, handleFal } from "../src/fal.js";

const src = "https://v3b.fal.media/files/b/abc/song.m4a";

test("a studio take only covers audio on fal's CDN, with sane tempo, key and strength", () => {
  const ok = checkStudio({ source_audio_url: src, prompt: "boom bap", bpm: 88, key_scale: "G minor", cover_strength: 0.5 });
  assert.equal(ok.model, "fal-ai/ace-step-1.5/cover");
  assert.equal(ok.params.lyrics, "[Instrumental]");
  assert.equal(ok.params.cover_strength, 0.5);
  assert.match(checkStudio({ source_audio_url: "https://evil.example/x.m4a", prompt: "x" }).error, /fal upload/);
  assert.match(checkStudio({ source_audio_url: "http://v3b.fal.media/x", prompt: "x" }).error, /fal upload/);
  assert.match(checkStudio({ source_audio_url: src, prompt: "x", cover_strength: 0.05 }).error, /cover_strength/);
  assert.match(checkStudio({ source_audio_url: src, prompt: "x", key_scale: "H minor" }).error, /key_scale/);
  assert.match(checkStudio({ source_audio_url: src, prompt: "" }).error, /prompt/);
  assert.match(checkStudio({ source_audio_url: src, prompt: "x", bpm: 900 }).error, /bpm/);
});

test("a loop is short and instrumental; uploads are audio only", () => {
  const loop = checkLoop({ prompt: "trap", bpm: 140, key_scale: "F# minor", duration: 20 });
  assert.equal(loop.model, "fal-ai/ace-step-1.5");
  assert.equal(loop.params.duration, 20);
  assert.match(checkLoop({ prompt: "trap", duration: 200 }).error, /duration/);
  assert.equal(checkUpload({ content_type: "audio/mp4", file_name: "a.m4a" }).params.file_name, "a.m4a");
  assert.equal(checkUpload({ content_type: "audio/mp4", file_name: "../../x" }).params.file_name, "song.m4a");
  assert.match(checkUpload({ content_type: "image/png" }).error, /audio/);
});

test("the finished job's audio comes from audio or audios", () => {
  assert.equal(audioURL({ audio: { url: "a" } }), "a");
  assert.equal(audioURL({ audios: [{ url: "b" }] }), "b");
  assert.equal(audioURL({}), null);
});

const reply = (status, body) => new Response(JSON.stringify(body), { status });
const fail = (status, type, message) => reply(status, { type: "error", error: { type, message } });

test("routes start a job, count it, poll it, and never send the key to the app", async () => {
  const calls = [];
  const fetcher = async (u, init) => {
    calls.push({ u, auth: init.headers.authorization });
    if (u.endsWith("/cover")) return new Response(JSON.stringify({ request_id: "0123456789abcdef-1" }));
    if (u.endsWith("/status")) return new Response(JSON.stringify({ status: "COMPLETED" }));
    return new Response(JSON.stringify({ audio: { url: "https://v3b.fal.media/out.flac" }, bpm: 88 }));
  };
  let counted = 0;
  const count = async () => { counted++; return null; };
  const env = { FAL_KEY: "secret" };
  const start = new Request("http://x/fal/studio", { method: "POST", body: JSON.stringify({ source_audio_url: src, prompt: "x" }) });
  const started = await handleFal({ request: start, url: new URL(start.url), env, fetcher, count, reply, fail });
  assert.deepEqual(await started.json(), { id: "0123456789abcdef-1" });
  assert.equal(counted, 1);
  const poll = new Request("http://x/fal/result/0123456789abcdef-1");
  const done = await (await handleFal({ request: poll, url: new URL(poll.url), env, fetcher, count, reply, fail })).json();
  assert.equal(done.status, "done");
  assert.equal(done.audio_url, "https://v3b.fal.media/out.flac");
  assert.ok(calls.every((c) => c.auth === "Key secret"));
  assert.ok(!JSON.stringify(done).includes("secret"));
  const limited = await handleFal({ request: new Request("http://x/fal/loop", { method: "POST", body: JSON.stringify({ prompt: "x" }) }), url: new URL("http://x/fal/loop"), env, fetcher, count: async () => fail(429, "rate_limit_error", "no"), reply, fail });
  assert.equal(limited.status, 429);
  const noKey = await handleFal({ request: poll, url: new URL(poll.url), env: {}, fetcher, count, reply, fail });
  assert.equal(noKey.status, 503);
});
