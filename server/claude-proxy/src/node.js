// Runs the same proxy (index.js) as a plain Node server, for Railway or any container host.
// The Worker's `env` comes from process.env; the USAGE counters live in a small JSON file
// on a volume (USAGE_FILE), so daily limits survive restarts. Request bodies are never logged.
import { createServer } from "node:http";
import { readFileSync, writeFileSync, renameSync, mkdirSync } from "node:fs";
import { dirname } from "node:path";
import worker from "./index.js";

// A tiny KV with the two calls countUsage needs (get/put with expirationTtl).
export function fileStore(path) {
  let data = {};
  try { data = JSON.parse(readFileSync(path, "utf8")); } catch { data = {}; }
  const now = () => Date.now();
  const save = () => {
    mkdirSync(dirname(path), { recursive: true });
    const temp = `${path}.tmp`;
    writeFileSync(temp, JSON.stringify(data));
    renameSync(temp, path);
  };
  return {
    async get(key) {
      const entry = data[key];
      if (!entry) return null;
      if (entry.expires && entry.expires < now()) { delete data[key]; return null; }
      return entry.value;
    },
    async put(key, value, options = {}) {
      const ttl = Number(options.expirationTtl) || 0;
      data[key] = { value: String(value), expires: ttl ? now() + ttl * 1000 : 0 };
      for (const [k, entry] of Object.entries(data)) if (entry.expires && entry.expires < now()) delete data[k];
      save();
    },
  };
}

function environment() {
  const env = { ...process.env };
  if (process.env.USAGE_FILE) env.USAGE = fileStore(process.env.USAGE_FILE);
  return env;
}

async function toRequest(req, port) {
  const chunks = [];
  for await (const chunk of req) chunks.push(chunk);
  const body = chunks.length ? Buffer.concat(chunks) : undefined;
  const headers = new Headers();
  for (const [name, value] of Object.entries(req.headers)) if (typeof value === "string") headers.set(name, value);
  const hasBody = req.method !== "GET" && req.method !== "HEAD" && body;
  return new Request(`http://localhost:${port}${req.url}`, { method: req.method, headers, body: hasBody ? body : undefined });
}

export function start(port = Number(process.env.PORT) || 8080) {
  const env = environment();
  const server = createServer(async (req, res) => {
    try {
      const response = await worker.fetch(await toRequest(req, port), env);
      res.writeHead(response.status, Object.fromEntries(response.headers));
      res.end(Buffer.from(await response.arrayBuffer()));
    } catch {
      res.writeHead(500, { "content-type": "application/json" });
      res.end(JSON.stringify({ type: "error", error: { type: "api_error", message: "Proxy error" } }));
    }
  });
  server.listen(port, "0.0.0.0");
  return server;
}

if (import.meta.url === `file://${process.argv[1]}`) {
  start();
  console.log(`La Grilla Claude proxy listening on ${Number(process.env.PORT) || 8080}`);
}
