import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import {
  BridgeVisionInjectionSchema,
  PostAnalysisSchema,
  PRO_2D_TEMPLATES,
  SceneBlueprint2DSchema,
} from "../src/index";
import {
  detectFormatHint,
  detectPlatform,
  extractFirstUrl,
  extractYouTubeVideoId,
  isPrivateIp,
} from "../../video-engine-runtime/src/ingest/social-url-resolver";
import { choreograph2DBlueprint } from "../../domains/ai/src/builders/director-2d-choreographer.agent";

test("social-url-resolver extracts URLs and detects all 4 target platforms + formats", () => {
  assert.equal(
    extractFirstUrl("Loved this post on LinkedIn: https://lnkd.in/d8xYz12! Worth reading."),
    "https://lnkd.in/d8xYz12"
  );
  assert.equal(detectPlatform("https://www.youtube.com/shorts/abc12345678"), "youtube");
  assert.equal(detectPlatform("https://www.instagram.com/reel/C9xYz/"), "instagram");
  assert.equal(detectPlatform("https://fb.watch/abc123/"), "facebook");
  assert.equal(detectPlatform("https://lnkd.in/d8xYz12"), "linkedin");
  assert.equal(extractYouTubeVideoId("https://youtube.com/shorts/dQw4w9WgXcQ"), "dQw4w9WgXcQ");

  assert.equal(detectFormatHint({ url: "https://www.instagram.com/reel/xyz/" }), "reel");
  assert.equal(detectFormatHint({ url: "https://www.instagram.com/p/xyz/" }), "carousel");
  assert.equal(detectFormatHint({ mimeTypes: ["application/pdf"] }), "carousel");
  assert.equal(detectFormatHint({ mimeTypes: ["image/jpeg", "image/png"] }), "carousel");
  assert.equal(detectFormatHint({ mimeTypes: ["video/mp4"] }), "reel");
  assert.equal(detectFormatHint({ hasText: true }), "text_post");
});

test("SSRF IP guard blocks loopback, RFC1918, cloud metadata, and IPv6 private ranges", () => {
  assert.equal(isPrivateIp("127.0.0.1"), true);
  assert.equal(isPrivateIp("169.254.169.254"), true);
  assert.equal(isPrivateIp("10.0.0.5"), true);
  assert.equal(isPrivateIp("172.16.4.2"), true);
  assert.equal(isPrivateIp("192.168.1.1"), true);
  assert.equal(isPrivateIp("::1"), true);
  assert.equal(isPrivateIp("::ffff:192.168.1.5"), true);
  assert.equal(isPrivateIp("8.8.8.8"), false);
  assert.equal(isPrivateIp("142.250.190.46"), false);
});

test("Director2DChoreographerAgent enforces non-linear motion laws & compiles valid SceneBlueprint2D", async () => {
  const bp = await choreograph2DBlueprint({
    title: "3 Hook Patterns That Hold Attention",
    scriptLines: [
      "Stop starting your videos with Hey guys.",
      "Open with the problem your viewer already feels.",
      "Second, show proof before explaining your theory.",
      "Third, close with one clear next action.",
      "Save this framework before you hit record.",
    ],
    templateId: "architect_blueprint",
    aspectRatio: "9:16",
    sourceVisualStyle: "clean editorial cards, dark canvas",
  });

  const validated = SceneBlueprint2DSchema.parse(bp);
  assert.equal(validated.templateId, "architect_blueprint");
  assert.ok(validated.scenes.length >= 4 && validated.scenes.length <= 7);
  assert.equal(validated.directionCards.length, validated.scenes.length);
  for (const card of validated.directionCards) {
    assert.notEqual(card.easing, "linear" as any, "position/scale entrance must never be linear");
    assert.ok(card.staggerMs >= 80 && card.staggerMs <= 260);
    assert.ok(card.endMs > card.startMs);
  }
  assert.ok(PRO_2D_TEMPLATES.some((t) => t.id === validated.templateId));
});

test("Visual Bridge schema & end-to-end analysis contract round-trip cleanly", () => {
  const bridge = BridgeVisionInjectionSchema.parse({
    overallVisualStyle: "Minimalist dark background with bold white kinetic headline and emerald metric card",
    detectedFormat: "reel",
    shots: [
      {
        startMs: 0,
        endMs: 2500,
        description: "Centered bold hook card on dark slate canvas",
        framing: "card",
        onScreenText: "STOP LOSING VIEWERS",
        energy: "high",
        visualStyleCue: "spring pop entrance",
      },
    ],
  });
  assert.equal(bridge.shots.length, 1);

  const analysis = PostAnalysisSchema.parse({
    title: "Why 90% of Hooks Fail",
    summary: "Opens immediately with tension instead of a greeting.",
    hook: "Stop losing viewers in 2 seconds",
    hookScore: 88,
    coreAngle: "Show tension first",
    visualStyle: bridge.overallVisualStyle,
    pacing: "Fast 2.5s visual cuts",
    tone: "Sharp",
    whyItWorks: ["Zero fluff opener"],
    beats: [{ label: "Hook", startSec: 0, endSec: 2.5, summary: "Opens with bold problem" }],
    suggestedAngles: ["Apply to SaaS demos"],
    recommendedFormat: "reel_script",
    recommendedSlideCount: 6,
    hasVisualAnalysis: true,
  });
  assert.equal(analysis.hasVisualAnalysis, true);
  assert.equal(analysis.hookScore, 88);

  // Confirm temp directory cleanup works cleanly
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "trimqa-bridge-test-"));
  fs.writeFileSync(path.join(tmp, "frame_01.jpg"), Buffer.from([0xff, 0xd8, 0xff, 0xd9]));
  assert.ok(fs.existsSync(path.join(tmp, "frame_01.jpg")));
  fs.rmSync(tmp, { recursive: true, force: true });
  assert.equal(fs.existsSync(tmp), false);
});
