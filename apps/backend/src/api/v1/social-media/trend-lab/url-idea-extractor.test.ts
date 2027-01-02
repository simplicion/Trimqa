/** Run: npx tsx --test apps/backend/src/api/v1/social-media/trend-lab/url-idea-extractor.test.ts */
import test from "node:test";
import assert from "node:assert/strict";
import { YtDlpService } from "@workspace/video-engine-runtime";
import { extractUrlIdeaContext } from "../../../../services/shared-content/url-idea-extractor.service";

test("extractUrlIdeaContext extracts YouTube transcripts, web articles, and rejects SSRF URLs", async () => {
  const origFetch = globalThis.fetch;
  const origWorkerUrl = process.env.TREND_WORKER_URL;
  const origWorkerSecret = process.env.TREND_WORKER_SECRET;
  process.env.TREND_WORKER_URL = "http://trend-worker.test:4010";
  process.env.TREND_WORKER_SECRET = "test_secret";

  const requestedWorkerPaths: string[] = [];

  globalThis.fetch = (async (input: string | URL | Request, init?: RequestInit) => {
    const u = String(input);
    if (u.startsWith("http://trend-worker.test:4010/youtube-transcript")) {
      requestedWorkerPaths.push("/youtube-transcript");
      const parsed = JSON.parse(String(init?.body || "{}"));
      assert.equal(parsed.videoIdOrUrl, "dQw4w9WgXcQ");
      return new Response(
        JSON.stringify({ ok: true, videoId: "dQw4w9WgXcQ", text: "YouTube transcript on retention hooks." }),
        { status: 200, headers: { "content-type": "application/json" } }
      );
    }
    if (u.startsWith("http://trend-worker.test:4010/fetch")) {
      requestedWorkerPaths.push("/fetch");
      return new Response(
        JSON.stringify({
          pages: [
            {
              ok: true,
              title: "How Top Creators Hook Viewers",
              markdown: "# How Top Creators Hook Viewers\n\nOpening the first 2 seconds with visual tension boosts retention.",
              rendered: false,
            },
          ],
        }),
        { status: 200, headers: { "content-type": "application/json" } }
      );
    }
    if (u.includes("youtube.com/oembed")) {
      return new Response(
        JSON.stringify({ title: "Retention Masterclass", author_name: "CreatorLab" }),
        { status: 200, headers: { "content-type": "application/json" } }
      );
    }
    if (u.startsWith("https://example.com/article")) {
      return new Response("<html><title>Fallback</title></html>", {
        status: 200,
        headers: { "content-type": "text/html" },
      });
    }
    return origFetch(input, init);
  }) as typeof fetch;

  try {
    // 1. Plain text returns null
    const plain = await extractUrlIdeaContext({ input: "Just a normal topic about video editing", userId: "u_1" });
    assert.equal(plain, null);

    // 2. SSRF private IP blocked
    await assert.rejects(
      () => extractUrlIdeaContext({ input: "http://169.254.169.254/latest/meta-data/", userId: "u_1" }),
      /Unsafe or disallowed/i
    );

    // 3. YouTube URL uses youtube-transcript-api via trend-worker + oEmbed
    const yt = await extractUrlIdeaContext({
      input: "Make ideas from https://www.youtube.com/watch?v=dQw4w9WgXcQ",
      userId: "u_1",
    });
    assert.ok(yt);
    assert.equal(yt.platform, "youtube");
    assert.equal(yt.title, "Retention Masterclass");
    assert.ok(yt.extractedText.includes("YouTube transcript on retention hooks."));
    assert.ok(yt.extractorUsed.includes("youtube_transcript_api"));

    // 4. Web article URL uses trend-worker /fetch
    const article = await extractUrlIdeaContext({
      input: "https://example.com/article",
      userId: "u_1",
    });
    assert.ok(article);
    assert.equal(article.platform, "web");
    assert.equal(article.title, "How Top Creators Hook Viewers");
    assert.ok(article.extractedText.includes("Opening the first 2 seconds"));
    assert.ok(article.extractorUsed.includes("trend_worker_fetch"));
    assert.deepEqual(requestedWorkerPaths, ["/youtube-transcript", "/fetch"]);
  } finally {
    globalThis.fetch = origFetch;
    if (origWorkerUrl === undefined) delete process.env.TREND_WORKER_URL;
    else process.env.TREND_WORKER_URL = origWorkerUrl;
    if (origWorkerSecret === undefined) delete process.env.TREND_WORKER_SECRET;
    else process.env.TREND_WORKER_SECRET = origWorkerSecret;
  }
});

test("YtDlpService.parseSubtitleText cleans VTT/SRT timestamps and url-idea-extractor falls back to yt_dlp_subs when worker is IP-blocked", async () => {
  const cleaned = YtDlpService.parseSubtitleText(
    "WEBVTT\nKind: captions\n\n00:00:00.000 --> 00:00:02.000\n<c>Hook</c> viewers fast.\n\n00:00:02.000 --> 00:00:04.000\nHook viewers fast.\nCut dead silence."
  );
  assert.equal(cleaned, "Hook viewers fast. Cut dead silence.");

  const origFetch = globalThis.fetch;
  const origSubs = YtDlpService.fetchSubtitlesText;
  const origWorkerUrl = process.env.TREND_WORKER_URL;
  process.env.TREND_WORKER_URL = "http://trend-worker.test:4010";

  globalThis.fetch = (async (input: string | URL | Request) => {
    const u = String(input);
    if (u.startsWith("http://trend-worker.test:4010/youtube-transcript")) {
      return new Response(JSON.stringify({ ok: false, error: "YouTube blocked IP" }), {
        status: 200,
        headers: { "content-type": "application/json" },
      });
    }
    if (u.includes("youtube.com/oembed")) {
      return new Response(JSON.stringify({ title: "Blocked IP Recovery Test" }), {
        status: 200,
        headers: { "content-type": "application/json" },
      });
    }
    return origFetch(input);
  }) as typeof fetch;

  YtDlpService.fetchSubtitlesText = async () =>
    "Recovered subtitles via InnerTube tv/android_vr fallback without downloading video.";

  try {
    const res = await extractUrlIdeaContext({
      input: "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
      userId: "u_1",
    });
    assert.ok(res);
    assert.equal(res.platform, "youtube");
    assert.equal(res.title, "Blocked IP Recovery Test");
    assert.ok(res.extractorUsed.includes("yt_dlp_subs"));
    assert.ok(res.extractedText.includes("InnerTube tv/android_vr fallback"));
  } finally {
    YtDlpService.fetchSubtitlesText = origSubs;
    globalThis.fetch = origFetch;
    if (origWorkerUrl === undefined) delete process.env.TREND_WORKER_URL;
    else process.env.TREND_WORKER_URL = origWorkerUrl;
  }
});
