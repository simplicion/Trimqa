import assert from "node:assert/strict";
import {
  classifyYtDlpError,
  YtDlpService,
  detectPlatform,
  extractInstagramEmbedMedia,
  extractFacebookPublicMedia,
  extractLinkedInPublicMedia,
  extractTwitterFxMedia,
  extractTikTokPublicMedia,
  extractThreadsPublicMedia,
  extractSnapchatPublicMedia,
  extractYouTubeInnertubeFallback,
} from "../index";

async function runTests() {
  // 0. detectPlatform coverage across all supported social networks
  assert.equal(detectPlatform("https://www.youtube.com/watch?v=jNQXAC9IVRw"), "youtube");
  assert.equal(detectPlatform("https://youtube.com/shorts/hbVNV68LKy4"), "youtube");
  assert.equal(detectPlatform("https://www.instagram.com/reel/CNQceozHg0X/"), "instagram");
  assert.equal(detectPlatform("https://www.facebook.com/upfifilmcenter/videos/873824632987719/"), "facebook");
  assert.equal(detectPlatform("https://www.linkedin.com/posts/fathom-marine-inc_activity-6566728183180255232-CXsJ/"), "linkedin");
  assert.equal(detectPlatform("https://vm.tiktok.com/ZM6abc123/"), "tiktok");
  assert.equal(detectPlatform("https://x.com/spacex/status/1788310386846179345"), "x");
  assert.equal(detectPlatform("https://www.threads.net/@joshgad/post/C0Zh23nx3j0/"), "threads");
  assert.equal(detectPlatform("https://www.threads.com/@zuck/post/C9abc123/"), "threads");
  assert.equal(detectPlatform("https://www.snapchat.com/spotlight/W7_EDlXWTBiXAEEniNoMPwAA"), "snapchat");
  assert.equal(detectPlatform("https://t.snapchat.com/AbCdEf12"), "snapchat");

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

    // 7. X/Twitter fxtwitter MP4 variant sorting
    globalThis.fetch = (async () =>
      new Response(
        JSON.stringify({
          tweet: {
            text: "Starship flight test",
            media: {
              videos: [
                {
                  variants: [
                    { content_type: "video/mp4", bitrate: 600000, url: "https://video.twimg.com/low.mp4" },
                    { content_type: "video/mp4", bitrate: 2176000, url: "https://video.twimg.com/hd.mp4" },
                  ],
                },
              ],
            },
          },
        }),
        { status: 200 },
      )) as any;
    const tw = await extractTwitterFxMedia("https://x.com/spacex/status/1788310386846179345");
    assert.equal(tw?.platform, "x");
    assert.equal(tw?.candidates[0]?.url, "https://video.twimg.com/hd.mp4");

    // 8. TikTok rehydration extraction + Set-Cookie forwarding
    globalThis.fetch = (async () =>
      new Response(
        `<script id="__UNIVERSAL_DATA_FOR_REHYDRATION__">{"__DEFAULT_SCOPE__":{"webapp.video-detail":{"itemInfo":{"itemStruct":{"desc":"TikTok clip","video":{"downloadAddr":"https://v16.tiktokcdn.com/clip.mp4"}}}}}}</script>`,
        { status: 200, headers: { "set-cookie": "tt_chain_token=abc123; Path=/; HttpOnly" } },
      )) as any;
    const tt = await extractTikTokPublicMedia("https://www.tiktok.com/@creator/video/7270204570503056672");
    assert.equal(tt?.platform, "tiktok");
    assert.equal(tt?.candidates[0]?.url, "https://v16.tiktokcdn.com/clip.mp4");
    assert.equal(tt?.candidates[0]?.headers?.Cookie, "tt_chain_token=abc123");

    // 9. Threads SSR crawler extraction ignores static.cdninstagram.com/rsrc.php chrome loop
    globalThis.fetch = (async () =>
      new Response(
        `
        <meta property="og:title" content="Threads Reel"/>
        <script>{"loop":"https:\\/\\/static.cdninstagram.com\\/rsrc.php\\/y_\\/r\\/i8Ek3A1myhR.mp4"}</script>
        <meta property="og:video" content="https://scontent.cdninstagram.com/v/t50.2886-16/real_threads_clip.mp4"/>
        `,
        { status: 200 },
      )) as any;
    const th = await extractThreadsPublicMedia("https://www.threads.net/@joshgad/post/C0Zh23nx3j0/");
    assert.equal(th?.platform, "threads");
    assert.equal(th?.candidates.length, 1);
    assert.equal(th?.candidates[0]?.url, "https://scontent.cdninstagram.com/v/t50.2886-16/real_threads_clip.mp4");

    // 10. Snapchat Spotlight extraction (og:video / twitter:player:stream / bolt-gcdn.sc-cdn.net)
    globalThis.fetch = (async () =>
      new Response(
        `
        <meta property="og:title" content="Spotlight Clip"/>
        <meta property="og:video" content="https://bolt-gcdn.sc-cdn.net/y/spotlight_clip.mp4"/>
        `,
        { status: 200 },
      )) as any;
    const sc = await extractSnapchatPublicMedia("https://www.snapchat.com/spotlight/W7_EDlXWTBiXAEEniNoMPwAA");
    assert.equal(sc?.platform, "snapchat");
    assert.equal(sc?.candidates[0]?.url, "https://bolt-gcdn.sc-cdn.net/y/spotlight_clip.mp4");
  } finally {
    globalThis.fetch = origFetch;
  }

  console.log("multi-platform-extractor.test.ts: ALL PASSED");
}

runTests().catch((e) => {
  console.error(e);
  process.exit(1);
});

