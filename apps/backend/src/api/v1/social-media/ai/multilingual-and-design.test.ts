import test from "node:test";
import assert from "node:assert/strict";
import express from "express";
import http from "node:http";
import {
  buildDeterministicCarouselDesign,
  detectLanguageFromInstruction,
  getProjectContentLanguages,
} from "@workspace/ai";
import { contrastRatioHex } from "@workspace/video-contracts";
import { toCreativeBrand } from "@workspace/social-media";
import { buildRepurposeSourceBrief } from "../../../../services/shared-content/repurpose.service";
import { createCloudAiRouter } from "./cloud-ai.routes";

function startApp(app: express.Express): Promise<{ server: http.Server; baseUrl: string }> {
  return new Promise((resolve) => {
    const server = app.listen(0, "127.0.0.1", () => {
      const addr = server.address() as any;
      resolve({ server, baseUrl: `http://127.0.0.1:${addr.port}` });
    });
  });
}

test("keep_original EXCLUDES active project brand/niche while adapt_to_brand INCLUDES it", () => {
  const brand = "Brand: 180Trafficdirector\nIndustry: Paid Ads & Cloaking\nPositioning: Scale high-risk ad accounts";
  const keepBrief = buildRepurposeSourceBrief({
    sourcePlatform: "instagram",
    sourceFormat: "reel",
    sourceTitle: "Cloud Engineering Career Path at Jetking",
    transcript: "How Netflix runs cloud infrastructure with DevOps engineers.",
    slideTexts: [],
    analysis: null,
    request: { targetFormat: "carousel", topicMode: "keep_original" },
    brandContext: brand,
    language: { code: "en", scriptMode: "native", englishMixLevel: "balanced" },
  });
  assert.equal(keepBrief.topicMode, "keep_original");
  assert.ok(!keepBrief.sourceBrief.includes("180Trafficdirector"), "must NOT leak unrelated project name");
  assert.ok(!keepBrief.sourceBrief.includes("Cloaking"), "must NOT hijack topic into ads/cloaking");
  assert.match(keepBrief.sourceBrief, /KEEP the EXACT SAME subject matter/);

  const adaptBrief = buildRepurposeSourceBrief({
    sourcePlatform: "instagram",
    sourceFormat: "reel",
    sourceTitle: "Cloud Engineering Career Path",
    transcript: "How Netflix runs cloud infrastructure.",
    slideTexts: [],
    analysis: null,
    request: { targetFormat: "carousel", topicMode: "adapt_to_brand" },
    brandContext: brand,
  });
  assert.equal(adaptBrief.topicMode, "adapt_to_brand");
  assert.ok(adaptBrief.sourceBrief.includes("180Trafficdirector"));
});

test("detectLanguageFromInstruction catches Hinglish, Tenglish, Marathilish, and native target requests", () => {
  assert.deepEqual(detectLanguageFromInstruction("Convert this hook into Tenglish"), {
    code: "te",
    scriptMode: "roman_mix",
    englishMixLevel: "balanced",
  });
  assert.deepEqual(detectLanguageFromInstruction("Rewrite in Hinglish and make it tighter"), {
    code: "hi",
    scriptMode: "roman_mix",
    englishMixLevel: "balanced",
  });
  assert.deepEqual(detectLanguageFromInstruction("Turn into Marathilish"), {
    code: "mr",
    scriptMode: "roman_mix",
    englishMixLevel: "balanced",
  });
  assert.deepEqual(detectLanguageFromInstruction("Translate this to French"), {
    code: "fr",
    scriptMode: "native",
    englishMixLevel: "balanced",
  });
  assert.deepEqual(detectLanguageFromInstruction("Write in Telugu in English letters"), {
    code: "te",
    scriptMode: "roman_mix",
    englishMixLevel: "balanced",
  });
});

test("buildDeterministicCarouselDesign parses prompt colors, motifs, handle, and guarantees WCAG AA", () => {
  const spec = buildDeterministicCarouselDesign({
    prompt: "Warm cream editorial style with dot grid, cobalt blue accent, add @princebuilds",
    slides: [
      { index: 1, role: "hook", headline: "Hook", body: "" },
      { index: 2, role: "proof", headline: "Proof", body: "" },
    ],
    creatorName: "Prince",
  });
  assert.equal(spec.theme, "editorial_cream");
  assert.equal(spec.visualMotif, "dots");
  assert.equal(spec.creatorName, "Prince");
  assert.equal(spec.creatorHandle, "@princebuilds");
  assert.equal(spec.palette.accent, "#2563EB");
  assert.ok(contrastRatioHex(spec.palette.background, spec.palette.ink) >= 4.5);
  assert.ok(contrastRatioHex(spec.palette.surface, spec.palette.ink) >= 4.5);
});

test("toCreativeBrand injects carousel language directive into promptContext", () => {
  const creative = toCreativeBrand({
    projectName: "Creator Lab",
    brandName: "Creator Lab",
    colors: { primary: "#0066FF", accent: "#3B82F6", background: "#09090B", text: "#FAFAFA" },
    font: "Inter",
    forbiddenWords: [],
    ctas: [],
    audience: { primary: "", pains: [], desires: [] },
    voice: { tone: "Direct", style: "", forbiddenWords: [], forbiddenTopics: [], rules: [] },
    toPromptContext: () => "BRAND: Creator Lab",
    pillars: [],
    metadata: {
      contentLanguages: {
        video: { code: "hi", scriptMode: "roman_mix", englishMixLevel: "balanced" },
        carousel: { code: "te", scriptMode: "roman_mix", englishMixLevel: "balanced" },
        textPost: { code: "en", scriptMode: "native", englishMixLevel: "balanced" },
      },
    },
  } as any);
  assert.match(creative.promptContext, /Tenglish/);
  assert.equal(getProjectContentLanguages({ metadata: { contentLanguages: { video: { code: "mr", scriptMode: "native" } } } }).video.code, "mr");
});

test("cloud-ai routes enforce 401 auth, 413 oversized body on /transform, and 429 rate-limit on /transform & /carousel-design", async () => {
  let hits = 0;
  const router = createCloudAiRouter({
    incrRate: async () => ++hits,
    getSpend: async () => 0,
    incrSpend: async () => 0,
    checkBilling: async () => ({ status: "active", hasActiveSubscription: true }),
    getSettings: async () => ({ aiProvider: "gemini" } as any),
    runGenerate: async () => ({ text: "{}", provider: "gemini", model: "gemini-3.8-flash", attempts: [] }),
  });

  const app = express();
  app.use(express.json({ limit: "1mb" }));
  app.use((req, _res, next) => {
    if (req.headers["x-test-auth"] === "yes") {
      (req as any).user = { id: "u1", companyId: "c1", email: "u@test.dev" };
    }
    next();
  });
  app.use("/ai", router);

  const { server, baseUrl } = await startApp(app);
  try {
    const unauth = await fetch(`${baseUrl}/ai/transform`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ contentType: "text_post", instruction: "Shorten", currentContent: { content: "hi" } }),
    });
    assert.equal(unauth.status, 401);

    const tooBig = await fetch(`${baseUrl}/ai/transform`, {
      method: "POST",
      headers: { "Content-Type": "application/json", "x-test-auth": "yes" },
      body: JSON.stringify({
        contentType: "text_post",
        instruction: "Shorten",
        currentContent: { content: "x".repeat(18_000) },
      }),
    });
    assert.equal(tooBig.status, 413);

    // Exhaust burst limit (default 20/min)
    hits = 25;
    const rlTransform = await fetch(`${baseUrl}/ai/transform`, {
      method: "POST",
      headers: { "Content-Type": "application/json", "x-test-auth": "yes" },
      body: JSON.stringify({ contentType: "text_post", instruction: "Shorten", currentContent: { content: "hello" } }),
    });
    assert.equal(rlTransform.status, 429);

    const rlDesign = await fetch(`${baseUrl}/ai/carousel-design`, {
      method: "POST",
      headers: { "Content-Type": "application/json", "x-test-auth": "yes" },
      body: JSON.stringify({ prompt: "Warm cream", slides: [] }),
    });
    assert.equal(rlDesign.status, 429);
  } finally {
    server.closeAllConnections?.();
    await new Promise<void>((resolve) => server.close(() => resolve()));
  }
});
