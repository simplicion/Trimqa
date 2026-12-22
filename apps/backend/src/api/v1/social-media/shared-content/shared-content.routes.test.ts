import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import path from "node:path";
import express from "express";
import { PRO_2D_TEMPLATES } from "@workspace/video-contracts";
import { choreograph2DBlueprint, wcagContrastRatio } from "@workspace/ai";
import { assertSafePublicUrl } from "@workspace/video-engine-runtime";
import { prisma } from "@workspace/db";
import { reapExpiredBridgeDirs } from "../../../../services/shared-content/visual-analyzer.service";
import sharedContentRouter from "./shared-content.routes";

test("all 20 Pro 2D Templates meet WCAG AA contrast (>= 4.5:1) for ink on bg", () => {
  assert.equal(PRO_2D_TEMPLATES.length, 20);
  for (const tpl of PRO_2D_TEMPLATES) {
    const ratio = wcagContrastRatio(tpl.bg, tpl.ink);
    assert.ok(
      ratio >= 4.5,
      `Template ${tpl.id} contrast too low: bg=${tpl.bg} ink=${tpl.ink} ratio=${ratio.toFixed(2)}`
    );
  }
});

test("assertSafePublicUrl blocks loopback, metadata, and private hosts", async () => {
  for (const bad of [
    "http://127.0.0.1:8080/secret",
    "http://169.254.169.254/latest/meta-data/",
    "http://localhost:4005/health",
    "http://10.0.0.12/internal",
    "file:///etc/passwd",
  ]) {
    await assert.rejects(() => assertSafePublicUrl(bad));
  }
});

test("Director2DChoreographerAgent clamps primary node coordinates into safe zone", async () => {
  const bp = await choreograph2DBlueprint({
    title: "Safe Zone Audit",
    scriptLines: [
      "First hook sentence for safe zone validation.",
      "Second sentence explains the mechanism clearly.",
      "Third sentence gives proof.",
      "Fourth sentence gives a crisp call to action.",
    ],
    templateId: "warm_cream_editorial",
    brandAccentHex: "#FFFFFE",
  });
  assert.notEqual(bp.palette.accent.toUpperCase(), "#FFFFFE");
  for (const scene of bp.scenes) {
    for (const node of scene.nodes as any[]) {
      if ((node.width ?? 0) < 0.96) {
        assert.ok(node.x >= 0.1 && node.x <= 0.9, `node ${node.id} x=${node.x} out of safe zone`);
      }
      if ((node.height ?? 0) < 0.92) {
        assert.ok(node.y >= 0.1 && node.y <= 0.84, `node ${node.id} y=${node.y} out of safe zone`);
      }
    }
  }
});

test("reapExpiredBridgeDirs removes directories older than TTL and preserves fresh ones", () => {
  const root = path.resolve(process.cwd(), "uploads", "shared-bridge");
  fs.mkdirSync(root, { recursive: true });
  const oldDir = path.join(root, "__test_old_bridge");
  const newDir = path.join(root, "__test_new_bridge");
  fs.mkdirSync(oldDir, { recursive: true });
  fs.mkdirSync(newDir, { recursive: true });
  const oldTime = new Date(Date.now() - 30 * 60 * 60 * 1000);
  fs.utimesSync(oldDir, oldTime, oldTime);

  const removed = reapExpiredBridgeDirs(24 * 60 * 60 * 1000);
  assert.ok(removed >= 1);
  assert.equal(fs.existsSync(oldDir), false);
  assert.equal(fs.existsSync(newDir), true);
  fs.rmSync(newDir, { recursive: true, force: true });
});

test("shared-content routes enforce 401 auth, tenant isolation 404, PATCH edit, attach-video, and bridge lock", async () => {
  const items = new Map<string, any>();
  const outputs = new Map<string, any>();
  const origItem = (prisma as any).sharedContentItem;
  const origOut = (prisma as any).sharedContentOutput;
  let seq = 1;

  (prisma as any).sharedContentItem = {
    findMany: async ({ where }: any) =>
      [...items.values()]
        .filter((i) => i.companyId === where.companyId)
        .map((i) => ({ ...i, outputs: [...outputs.values()].filter((o) => o.sharedItemId === i.id) })),
    findFirst: async ({ where }: any) => {
      const i = items.get(where.id);
      if (!i || i.companyId !== where.companyId) return null;
      return { ...i, outputs: [...outputs.values()].filter((o) => o.sharedItemId === i.id) };
    },
    create: async ({ data }: any) => {
      const id = `item_${seq++}`;
      const row = { id, createdAt: new Date(), updatedAt: new Date(), ...data };
      items.set(id, row);
      return row;
    },
    update: async ({ where, data }: any) => {
      const row = { ...(items.get(where.id) || {}), ...data, updatedAt: new Date() };
      items.set(where.id, row);
      return row;
    },
    delete: async ({ where }: any) => {
      items.delete(where.id);
      return { id: where.id };
    },
  };
  (prisma as any).sharedContentOutput = {
    findFirst: async ({ where }: any) => {
      const o = outputs.get(where.id);
      if (!o || o.companyId !== where.companyId) return null;
      if (where.sharedItemId && o.sharedItemId !== where.sharedItemId) return null;
      return o;
    },
    create: async ({ data }: any) => {
      const id = `out_${seq++}`;
      const row = { id, createdAt: new Date(), updatedAt: new Date(), ...data };
      outputs.set(id, row);
      return row;
    },
    update: async ({ where, data }: any) => {
      const row = { ...(outputs.get(where.id) || {}), ...data, updatedAt: new Date() };
      outputs.set(where.id, row);
      return row;
    },
  };

  items.set("seed_a", { id: "seed_a", companyId: "co_A", projectId: "p_A", title: "Alpha Reel", status: "ready", createdAt: new Date(), updatedAt: new Date() });
  outputs.set("out_a", { id: "out_a", sharedItemId: "seed_a", companyId: "co_A", outputType: "reel_script", title: "Draft", status: "ready", payloadJson: { script: "Old script", lines: ["Old script"] }, createdAt: new Date(), updatedAt: new Date() });

  const app = express();
  app.use(express.json());
  app.use((req: any, _res, next) => {
    const co = req.headers["x-test-company"];
    if (co) req.user = { id: "u1", companyId: String(co) };
    next();
  });
  app.use("/shared", sharedContentRouter);

  const server = http.createServer(app);
  await new Promise<void>((r) => server.listen(0, "127.0.0.1", () => r()));
  const base = `http://127.0.0.1:${(server.address() as any).port}/shared`;

  const prevMode = process.env.SHARED_VISION_MODE;
  const prevSecret = process.env.BRIDGE_ADMIN_SECRET;
  try {
    assert.equal((await fetch(base)).status, 401);
    assert.equal((await fetch(`${base}/seed_a`, { headers: { "x-test-company": "co_A" } })).status, 200);
    assert.equal((await fetch(`${base}/seed_a`, { headers: { "x-test-company": "co_B" } })).status, 404);
    assert.equal((await fetch(`${base}/seed_a`, { method: "DELETE", headers: { "x-test-company": "co_B" } })).status, 404);

    const badIngest = await fetch(`${base}/ingest`, {
      method: "POST",
      headers: { "content-type": "application/json", "x-test-company": "co_A" },
      body: JSON.stringify({ projectId: "p_A" }),
    });
    assert.equal(badIngest.status, 400);

    const patchRes = await fetch(`${base}/seed_a/outputs/out_a`, {
      method: "PATCH",
      headers: { "content-type": "application/json", "x-test-company": "co_A" },
      body: JSON.stringify({ script: "New hook line\nSecond beat line" }),
    });
    assert.equal(patchRes.status, 200);
    const patched: any = await patchRes.json();
    assert.deepEqual(patched.output.payloadJson.lines, ["New hook line", "Second beat line"]);

    const attachRes = await fetch(`${base}/seed_a/outputs/out_a/attach-video`, {
      method: "POST",
      headers: { "content-type": "application/json", "x-test-company": "co_A" },
      body: JSON.stringify({ localVideoPath: "draft_123", title: "My 2D Video", durationMs: 12000 }),
    });
    assert.equal(attachRes.status, 201);
    const attached: any = await attachRes.json();
    assert.equal(attached.output.outputType, "video_2d");

    process.env.SHARED_VISION_MODE = "auto";
    assert.equal((await fetch(`${base}/seed_a/bridge-frames`, { headers: { "x-test-company": "co_A" } })).status, 404);
    process.env.SHARED_VISION_MODE = "bridge";
    process.env.BRIDGE_ADMIN_SECRET = "top-secret-bridge";
    assert.equal((await fetch(`${base}/seed_a/bridge-frames`, { headers: { "x-test-company": "co_A", "x-bridge-secret": "wrong" } })).status, 404);
    // Notice seed_a has no bridgeDir so authorized call returns 404 NO_FRAMES rather than DISABLED
    const authedBridge = await fetch(`${base}/seed_a/bridge-frames`, { headers: { "x-test-company": "co_A", "x-bridge-secret": "top-secret-bridge" } });
    const authedBody: any = await authedBridge.json();
    assert.equal(authedBody.code, "NO_FRAMES");

    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "sc-route-"));
    fs.rmSync(tmp, { recursive: true, force: true });
  } finally {
    process.env.SHARED_VISION_MODE = prevMode;
    process.env.BRIDGE_ADMIN_SECRET = prevSecret;
    (prisma as any).sharedContentItem = origItem;
    (prisma as any).sharedContentOutput = origOut;
    await new Promise<void>((r) => server.close(() => r()));
  }
});
