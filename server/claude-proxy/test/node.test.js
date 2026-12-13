import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileStore, start } from "../src/node.js";
import { countUsage } from "../src/policy.js";

test("the file store keeps daily counts across a restart", async () => {
  const path = join(mkdtempSync(join(tmpdir(), "usage-")), "usage.json");
  let store = fileStore(path);
  const limits = { dailyLimit: 2, imageLimit: 1 };
  assert.equal((await countUsage(store, "t1", "2026-12-02", limits)).allowed, true);
  store = fileStore(path);
  assert.equal((await countUsage(store, "t1", "2026-12-02", limits)).allowed, true);
  assert.equal((await countUsage(store, "t1", "2026-12-02", limits)).allowed, false);
  assert.equal((await countUsage(store, "t2", "2026-12-02", limits)).allowed, true);
});

test("the Node server answers health, refuses unknown codes and wrong paths", async () => {
  process.env.ACCESS_CODES = "good-code";
  process.env.ALLOWED_MODELS = "claude-haiku-5-5";
  delete process.env.ANTHROPIC_API_KEY;
  const server = start(18087);
  try {
    const health = await fetch("http://127.0.0.1:18087/health");
    assert.equal(health.status, 200);
    assert.deepEqual(await health.json(), { ok: true, key: false, studio: false });
    const unknown = await fetch("http://127.0.0.1:18087/v1/messages", { method: "POST", headers: { "x-lagrilla-code": "bad" }, body: "{}" });
    assert.equal(unknown.status, 401);
    const noKey = await fetch("http://127.0.0.1:18087/v1/messages", { method: "POST", headers: { "x-lagrilla-code": "good-code" }, body: "{}" });
    assert.equal(noKey.status, 503);
    const join = await fetch("http://127.0.0.1:18087/join?code=t1-abcd1234");
    assert.equal(join.status, 200);
    assert.match(await join.text(), /lagrilla:\/\/claude\?code=t1-abcd1234/);
    const hostile = await (await fetch("http://127.0.0.1:18087/join?code=%3Cscript%3E")).text();
    assert.doesNotMatch(hostile, /<script>/);
    const wrong = await fetch("http://127.0.0.1:18087/other");
    assert.equal(wrong.status, 404);
  } finally {
    server.close();
  }
});

test("codes carry their own daily limit and every code shares a global ceiling", async () => {
  const { parseCodes } = await import("../src/index.js");
  const codes = parseCodes("t1-a, ipa-b:3 ,bad:x");
  assert.equal(codes.get("t1-a"), undefined);
  assert.equal(codes.get("ipa-b"), 3);
  assert.equal(codes.has("bad"), true);
  const path = join(mkdtempSync(join(tmpdir(), "usage-")), "usage.json");
  const store = fileStore(path);
  const day = "2026-12-02";
  for (let i = 0; i < 2; i++) assert.equal((await countUsage(store, "_all", day, { dailyLimit: 2, imageLimit: Infinity })).allowed, true);
  assert.equal((await countUsage(store, "_all", day, { dailyLimit: 2, imageLimit: Infinity })).allowed, false);
});
