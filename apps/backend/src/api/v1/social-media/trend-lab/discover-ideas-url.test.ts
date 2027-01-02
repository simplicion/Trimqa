/** Run: npx tsx --test apps/backend/src/api/v1/social-media/trend-lab/discover-ideas-url.test.ts */
import test from "node:test";
import assert from "node:assert/strict";
import { PlatformTeamService } from "@workspace/social-media";

function makeSvc(resolveInputUrl?: (p: { input: string; userId: string }) => Promise<any>) {
  let capturedPrompt = "";
  const svc = new PlatformTeamService({
    db: {
      project: {
        findFirst: async () => ({ id: "p1", name: "Trimqa Studio", description: "AI video tools" }),
      },
    },
    createLLM: async () => ({
      complete: async (args: any) => {
        capturedPrompt = `${args?.system || ""}\n${args?.prompt || ""}`;
        return {
          text: JSON.stringify({
            ideas: [
              {
                title: "3 Editing Workflows That Save 5 Hours",
                angle: "Creators waste time manually cutting pauses",
                hook: "Stop cutting video pauses by hand.",
                summary: "Walk through automated transcription and kinetic captions.",
                recommendedFormats: ["short_video", "carousel"],
                sourceQuote: "",
                sourceUrl: "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
              },
              {
                title: "Why Dead Air Kills Watch Time",
                angle: "Silence tightening keeps retention high",
                hook: "Dead air is costing you half your viewers.",
                summary: "Compare raw vs tightened pacing in short-form reels.",
                recommendedFormats: ["text", "short_video"],
                sourceQuote: "",
                sourceUrl: "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
              },
            ],
          }),
          usage: { inputTokens: 120, outputTokens: 80 },
        };
      },
    } as any),
    loadBrand: async () => ({ profile: null, promptContext: "Brand: Trimqa Studio" }),
    liveMetrics: async () => [],
    now: () => new Date("2027-01-02T00:00:00Z"),
    resolveInputUrl,
  });
  return { svc, getCapturedPrompt: () => capturedPrompt };
}

test("discoverIdeas resolves YouTube/article URLs via resolveInputUrl and returns sourceMeta", async () => {
  const { svc, getCapturedPrompt } = makeSvc(async ({ input }) => ({
    url: input.trim(),
    canonicalUrl: "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
    platform: "youtube",
    title: "How Creators Edit Shorts 5x Faster",
    extractedText: "In this video we show how automated pause tightening speeds up retention.",
    searchTopic: "How Creators Edit Shorts 5x Faster",
    extractorUsed: "youtube_oembed+youtube_transcript_api",
    warning: null,
  }));

  const res: any = await svc.discoverIdeas("instagram", {
    userId: "u_1",
    projectId: "p1",
    body: { input: "https://www.youtube.com/watch?v=dQw4w9WgXcQ" },
  });

  assert.equal(res.ideas.length, 2);
  assert.equal(res.sourceMeta.platform, "youtube");
  assert.equal(res.sourceMeta.title, "How Creators Edit Shorts 5x Faster");
  assert.equal(res.sourceMeta.extractorUsed, "youtube_oembed+youtube_transcript_api");
  assert.ok(getCapturedPrompt().includes("automated pause tightening"));
});

test("discoverIdeas rejects unsafe/private URLs with 400 and unextractable bare URLs with 422", async () => {
  const ssrf = makeSvc(async () => {
    throw new Error("Unsafe or disallowed URL: Private or loopback IP addresses are blocked.");
  });
  await assert.rejects(
    () => ssrf.svc.discoverIdeas("instagram", { userId: "u_1", body: { input: "http://127.0.0.1/secret" } }),
    (err: any) => err?.statusCode === 400
  );

  const empty = makeSvc(async () => ({
    url: "https://example.com/private-post",
    canonicalUrl: "https://example.com/private-post",
    platform: "instagram",
    title: "",
    extractedText: "",
    searchTopic: "",
    extractorUsed: "none",
    warning: "Login required to read this post.",
  }));
  await assert.rejects(
    () => empty.svc.discoverIdeas("instagram", { userId: "u_1", body: { input: "https://example.com/private-post" } }),
    (err: any) => err?.statusCode === 422 && /Login required/.test(err.message)
  );
});
