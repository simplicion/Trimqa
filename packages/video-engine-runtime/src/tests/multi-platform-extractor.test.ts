import assert from "node:assert/strict";
import {
  classifyYtDlpError,
  YtDlpService,
  extractInstagramEmbedMedia,
  extractFacebookPublicMedia,
  extractLinkedInPublicMedia,
  extractYouTubeInnertubeFallback,
} from "../index";

async function runTests() {
  // 1. classifyYtDlpError tests
  assert.equal(
    classifyYtDlpError("ERROR: [youtube] HMs_b25bDbg: Sign in to confirm you're not a bot."),
    "DATACENTER_BOT_BLOCK",
  );
  assert.equal(classifyYtDlpError("HTTP Error 429: Too Many Requests"), "DATACENTER_BOT_BLOCK");
  assert.equal(classifyYtDlpError("Private video. Sign in if you've been granted access"), "AUTH_REQUIRED");
  assert.equal(classifyYtDlpError("Unsupported URL: https://example.com/unknown"), "EXTRACTION_FAILED");

  const origFetch = globalThis.fetch;
  try {
    // 2. YouTube Shorts ID parsing in fetchYouTubeOembed
    globalThis.fetch = (async () =>
      new Response(JSON.stringify({ title: "Shorts Demo", author_name: "Creator", thumbnail_url: "https://i.ytimg.com/vi/HMs_b25bDbg/hqdefault.jpg" }), {
        status: 200,
        headers: { "Content-Type": "application/json" },
      })) as any;
    const oembed = await YtDlpService.fetchYouTubeOembed("https://youtube.com/shorts/HMs_b25bDbg?si=abc");
    assert.equal(oembed?.id, "HMs_b25bDbg");

    // 3. Instagram /embed/captioned/ extraction (Note: unit mock HTML without hitting network)
    globalThis.fetch = (async () =>
      new Response(
        `<div class="Caption">Cool Reel</div><script>{"video_url":"https:\\/\\/video.cdninstagram.com\\/reel_1080p.mp4"}</script>`,
        { status: 200 },
      )) as any;
    const ig = await extractInstagramEmbedMedia("https://www.instagram.com/reel/C3abc123/");
    assert.equal(ig?.candidates[0]?.url, "https://video.cdninstagram.com/reel_1080p.mp4");
    assert.equal(ig?.candidates[0]?.type, "video");

    // 4. Facebook HD video extraction
    globalThis.fetch = (async () =>
      new Response(
        `<meta property="og:title" content="FB Clip" /><script>{"browser_native_hd_url":"https:\\/\\/video.fbcdn.net\\/hd_clip.mp4"}</script>`,
        { status: 200 },
      )) as any;
    const fb = await extractFacebookPublicMedia("https://www.facebook.com/watch/?v=123456");
    assert.equal(fb?.candidates[0]?.url, "https://video.fbcdn.net/hd_clip.mp4");

    // 5. LinkedIn data-sources highest bitrate selection
    globalThis.fetch = (async () =>
      new Response(
        `<meta property="og:title" content="LI Post"/><video data-sources="[{&quot;src&quot;:&quot;https://dms.licdn.com/low.mp4&quot;,&quot;bitrate&quot;:500000},{&quot;src&quot;:&quot;https://dms.licdn.com/hd1080.mp4&quot;,&quot;bitrate&quot;:2400000}]"></video>`,
        { status: 200 },
      )) as any;
    const li = await extractLinkedInPublicMedia("https://www.linkedin.com/posts/satya_test-activity-123-abc");
    assert.equal(li?.candidates[0]?.url, "https://dms.licdn.com/hd1080.mp4");

    // 6. YouTube InnerTube 1080x1920 Shorts + 1080p landscape selection (prefers <=1080p over 2160p)
    globalThis.fetch = (async () =>
      new Response(
        JSON.stringify({
          playabilityStatus: { status: "OK" },
          videoDetails: { title: "Vertical 1080p Short" },
          streamingData: {
            adaptiveFormats: [
              { itag: 401, width: 2160, height: 3840, mimeType: 'video/mp4; codecs="av01"', bitrate: 8000000, url: "https://rr1.googlevideo.com/4k" },
              { itag: 137, width: 1080, height: 1920, mimeType: 'video/mp4; codecs="avc1.640028"', bitrate: 2500000, url: "https://rr1.googlevideo.com/1080p" },
              { itag: 140, mimeType: 'audio/mp4; codecs="mp4a.40.2"', bitrate: 128000, url: "https://rr1.googlevideo.com/audio" },
            ],
          },
        }),
        { status: 200 },
      )) as any;
    const yt = await extractYouTubeInnertubeFallback("https://youtube.com/shorts/HMs_b25bDbg");
    assert.equal(yt?.candidates.length, 2);
    assert.equal(yt?.candidates[0]?.url, "https://rr1.googlevideo.com/1080p");
    assert.equal(yt?.candidates[1]?.url, "https://rr1.googlevideo.com/audio");
  } finally {
    globalThis.fetch = origFetch;
  }

  console.log("multi-platform-extractor.test.ts: ALL PASSED");
}

runTests().catch((e) => {
  console.error(e);
  process.exit(1);
});

