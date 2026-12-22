import assert from "node:assert/strict";
import test from "node:test";
import express from "express";
import { createCaptionTemplatesRouter } from "./caption-templates.routes";

async function startServer() {
  const app = express();
  app.use(express.json());
  app.use("/api/v1/social-media/caption-templates", createCaptionTemplatesRouter());
  return new Promise<{ base: string; close: () => Promise<void> }>((resolve) => {
    const server = app.listen(0, "127.0.0.1", () => {
      const addr = server.address() as { port: number };
      resolve({
        base: `http://127.0.0.1:${addr.port}`,
        close: () => new Promise((r) => server.close(() => r())),
      });
    });
  });
}

test("GET /caption-templates returns 52 built-in templates and starter community presets", async () => {
  const { base, close } = await startServer();
  try {
    const res = await fetch(`${base}/api/v1/social-media/caption-templates`);
    assert.equal(res.status, 200);
    const data = await res.json();
    assert.equal(data.success, true);
    assert.equal(data.builtInCount, 52);
    assert.equal(data.templates.length, 52);
    assert.ok(Array.isArray(data.community) && data.community.length >= 6);
    assert.ok(data.community.every((c: { handle: string }) => c.handle.startsWith("@")));
  } finally {
    await close();
  }
});

test("POST /caption-templates validates templateId, sanitizes @handle, and rejects invalid payloads", async () => {
  const { base, close } = await startServer();
  try {
    const bad = await fetch(`${base}/api/v1/social-media/caption-templates`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ name: "Bad", handle: "user", templateId: "DOES_NOT_EXIST" }),
    });
    assert.equal(bad.status, 400);

    const badHandle = await fetch(`${base}/api/v1/social-media/caption-templates`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ name: "XSS", handle: "<script>", templateId: "FOUNDER_PUNCH" }),
    });
    assert.equal(badHandle.status, 400);

    const ok = await fetch(`${base}/api/v1/social-media/caption-templates`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        name: "Clean Emerald",
        handle: "creator_in",
        templateId: "FOUNDER_PUNCH",
        overrides: { colors: { active: "#22C55E" } },
      }),
    });
    assert.equal(ok.status, 201);
    const created = await ok.json();
    assert.equal(created.success, true);
    assert.equal(created.preset.handle, "@creator_in");
    assert.equal(created.preset.templateId, "FOUNDER_PUNCH");
  } finally {
    await close();
  }
});
