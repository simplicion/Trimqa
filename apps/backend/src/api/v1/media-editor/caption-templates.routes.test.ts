import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import express from "express";
import { createCaptionTemplatesRouter } from "./caption-templates.routes";

async function startServer(storeFile?: string) {
  const app = express();
  app.use(express.json());
  app.use("/api/v1/social-media/caption-templates", createCaptionTemplatesRouter({ storeFile }));
  return new Promise<{ base: string; close: () => Promise<void> }>((resolve) => {
    const server = app.listen(0, "127.0.0.1", () => {
      const addr = server.address() as { port: number };
      resolve({
        base: `http://127.0.0.1:${addr.port}`,
        close: () => {
          server.closeAllConnections?.();
          return new Promise<void>((r) => server.close(() => r()));
        },
      });
    });
  });
}

test("GET /caption-templates returns 52 built-in templates and starter community presets", async () => {
  const tmpFile = path.join(os.tmpdir(), `trimqa-tpl-${Date.now()}-1.json`);
  const { base, close } = await startServer(tmpFile);
  try {
    const res = await fetch(`${base}/api/v1/social-media/caption-templates`);
    assert.equal(res.status, 200);
    const data = await res.json();
    assert.equal(data.success, true);
    assert.equal(data.builtInCount, 52);
    assert.equal(data.templates.length, 52);
    assert.ok(Array.isArray(data.community) && data.community.length >= 6);
    assert.ok(data.community.every((c: { handle: string }) => c.handle.startsWith("@")));
    assert.ok(data.community[0].likes >= data.community[1].likes, "default sort is popular");
  } finally {
    await close();
    fs.rmSync(tmpFile, { force: true });
  }
});

test("POST /caption-templates persists across router restarts, sorts by new, and blocks duplicates", async () => {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "trimqa-tpl-persist-"));
  const storeFile = path.join(tmpDir, "community.json");
  const s1 = await startServer(storeFile);
  try {
    const bad = await fetch(`${s1.base}/api/v1/social-media/caption-templates`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ name: "Bad", handle: "user", templateId: "DOES_NOT_EXIST" }),
    });
    assert.equal(bad.status, 400);

    const badHandle = await fetch(`${s1.base}/api/v1/social-media/caption-templates`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ name: "XSS", handle: "<script>", templateId: "FOUNDER_PUNCH" }),
    });
    assert.equal(badHandle.status, 400);

    const ok = await fetch(`${s1.base}/api/v1/social-media/caption-templates`, {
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

    const dup = await fetch(`${s1.base}/api/v1/social-media/caption-templates`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        name: "Clean Emerald",
        handle: "@creator_in",
        templateId: "FOUNDER_PUNCH",
      }),
    });
    assert.equal(dup.status, 409);
  } finally {
    await s1.close();
  }

  // Reload in a brand new router instance (simulating EC2 restart/deploy)
  const s2 = await startServer(storeFile);
  try {
    const res = await fetch(`${s2.base}/api/v1/social-media/caption-templates?sort=new`);
    assert.equal(res.status, 200);
    const data = await res.json();
    assert.equal(data.community[0].name, "Clean Emerald");
    assert.equal(data.community[0].handle, "@creator_in");
  } finally {
    await s2.close();
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});
