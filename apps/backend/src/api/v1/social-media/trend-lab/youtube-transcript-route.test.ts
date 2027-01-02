/** Run: npx tsx --test apps/backend/src/api/v1/social-media/trend-lab/youtube-transcript-route.test.ts */
import test from "node:test";
import assert from "node:assert/strict";
import express from "express";
import { createTrendLabRouter } from "./trend-lab.routes";

function makeApp() {
  const app = express();
  app.use(express.json());
  app.use((req, _res, next) => {
    (req as any).user = { id: "u_1" };
    next();
  });
  app.use("/projects/:id/trend-lab", createTrendLabRouter(() => ({} as any)));
  return app;
}

test("POST /youtube-transcript validates videoId/URL strictly (SSRF safe) and proxies to trend-worker", async () => {
  const origFetch = globalThis.fetch;
  const origUrl = process.env.TREND_WORKER_URL;
  process.env.TREND_WORKER_URL = "http://trend-worker.test:4010";
  let calledUrl = "";
  let calledBody: any = null;
  globalThis.fetch = (async (input: string | URL | Request, init?: RequestInit) => {
    const u = String(input);
    if (u.startsWith("http://trend-worker.test:4010")) {
      calledUrl = u;
      calledBody = JSON.parse(String(init?.body || "{}"));
      return new Response(
        JSON.stringify({ ok: true, videoId: "dQw4w9WgXcQ", language: "en", isGenerated: false, text: "hello world", segmentCount: 1, cached: false }),
        { status: 200, headers: { "content-type": "application/json" } }
      );
    }
    return origFetch(input, init);
  }) as typeof fetch;

  const server = makeApp().listen(0);
  try {
    const port = (server.address() as any).port;
    // Reject non-YouTube URLs
    const bad = await origFetch(`http://127.0.0.1:${port}/projects/p1/trend-lab/youtube-transcript`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ url: "http://169.254.169.254/latest/meta-data/" }),
    });
    assert.equal(bad.status, 400);

    // Accept valid YouTube URL and extract ID cleanly
    const good = await origFetch(`http://127.0.0.1:${port}/projects/p1/trend-lab/youtube-transcript`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=5s", languages: ["en"] }),
    });
    assert.equal(good.status, 200);
    const body: any = await good.json();
    assert.equal(body.success, true);
    assert.equal(body.available, true);
    assert.equal(body.videoId, "dQw4w9WgXcQ");
    assert.equal(body.text, "hello world");
    assert.equal(calledUrl, "http://trend-worker.test:4010/youtube-transcript");
    assert.deepEqual(calledBody, { videoIdOrUrl: "dQw4w9WgXcQ", languages: ["en"] });
  } finally {
    server.close();
    globalThis.fetch = origFetch;
    if (origUrl === undefined) delete process.env.TREND_WORKER_URL;
    else process.env.TREND_WORKER_URL = origUrl;
  }
});
