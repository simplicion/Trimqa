import { URL } from "url";
import { assertSafePublicUrl, detectPlatform, extractYouTubeVideoId, type SocialPlatform } from "./social-url-resolver";

export interface ExtractedMediaCandidate {
  url: string;
  type: "video" | "audio" | "image";
  title?: string;
  ext?: string;
  headers?: Record<string, string>;
}

export interface PlatformExtractionResult {
  platform: SocialPlatform | "x" | "tiktok" | "unknown";
  title: string;
  candidates: ExtractedMediaCandidate[];
  requiresAuth?: boolean;
}

const DESKTOP_UA =
  "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/133.0.0.0 Safari/537.36";
const META_CRAWLER_UA =
  "facebookexternalhit/1.1 (+http://www.facebook.com/externalhit_uatext.php)";

function decodeJsonEscapedUrl(raw: string): string {
  return raw
    .replace(/\\u0026/gi, "&")
    .replace(/\\u002F/gi, "/")
    .replace(/\\\//g, "/")
    .replace(/&amp;/gi, "&")
    .replace(/&quot;/gi, '"')
    .replace(/&#x([0-9a-f]+);/gi, (_, hex) => String.fromCodePoint(parseInt(hex, 16)))
    .replace(/&#(\d+);/g, (_, dec) => String.fromCodePoint(parseInt(dec, 10)))
    .trim();
}

function isLikelyStaticBrandLogo(url: string): boolean {
  const lower = url.toLowerCase();
  return (
    lower.includes("static.licdn.com") ||
    lower.includes("static.cdninstagram.com/rsrc.php") ||
    lower.includes("static.xx.fbcdn.net/rsrc.php") ||
    lower.includes("favicon") ||
    lower.includes("logo") ||
    lower.includes("sprite") ||
    lower.endsWith(".svg")
  );
}

async function safeFetchText(
  url: string,
  headers: Record<string, string> = {},
  timeoutMs = 12_000,
): Promise<{ status: number; text: string; finalUrl: string; cookieHeader?: string } | null> {
  try {
    let current = url;
    const cookies: string[] = [];
    for (let hop = 0; hop < 4; hop++) {
      await assertSafePublicUrl(current);
      const resp = await fetch(current, {
        method: "GET",
        redirect: "manual",
        headers: {
          "User-Agent": DESKTOP_UA,
          "Accept-Language": "en-US,en;q=0.9",
          ...(cookies.length > 0 ? { Cookie: cookies.join("; ") } : {}),
          ...headers,
        },
        signal: AbortSignal.timeout(timeoutMs),
      });
      const setCookies =
        typeof resp.headers.getSetCookie === "function" ? resp.headers.getSetCookie() : [];
      for (const rawCookie of setCookies) {
        const pair = rawCookie.split(";")[0]?.trim();
        if (pair && !cookies.includes(pair)) cookies.push(pair);
      }
      const loc = resp.headers.get("location");
      if (resp.status >= 300 && resp.status < 400 && loc) {
        current = new URL(loc, current).toString();
        continue;
      }
      const text = await resp.text();
      return {
        status: resp.status,
        text: text.slice(0, 1500 * 1024),
        finalUrl: current,
        ...(cookies.length > 0 ? { cookieHeader: cookies.join("; ") } : {}),
      };
    }
    return null;
  } catch {
    return null;
  }
}

export async function extractTwitterFxMedia(targetUrl: string): Promise<PlatformExtractionResult | null> {
  const m = targetUrl.match(/^https?:\/\/(?:(?:www|mobile)\.)?(?:twitter\.com|x\.com)\/([^/?#]+)\/status\/(\d+)/i);
  if (!m) return null;
  const [, handle, statusId] = m;

  for (const endpoint of [
    `https://api.fxtwitter.com/${handle}/status/${statusId}`,
    `https://api.vxtwitter.com/${handle}/status/${statusId}`,
  ]) {
    try {
      await assertSafePublicUrl(endpoint);
      const resp = await fetch(endpoint, {
        headers: { "User-Agent": DESKTOP_UA, Accept: "application/json" },
        signal: AbortSignal.timeout(10_000),
      });
      if (!resp.ok) continue;
      const data: any = await resp.json().catch(() => null);
      const tweet = data?.tweet || data;
      const candidates: ExtractedMediaCandidate[] = [];
      const title = String(tweet?.text || data?.text || `X post ${statusId}`).slice(0, 160);

      const videos = Array.isArray(tweet?.media?.videos) ? tweet.media.videos : [];
      for (const v of videos) {
        const variants = Array.isArray(v?.variants) ? v.variants : [];
        const mp4s = variants
          .filter((x: any) => String(x?.content_type || "").includes("mp4") && typeof x?.url === "string")
          .sort((a: any, b: any) => Number(b?.bitrate || 0) - Number(a?.bitrate || 0));
        const bestUrl = mp4s[0]?.url || v?.url;
        if (typeof bestUrl === "string" && bestUrl.startsWith("http")) {
          candidates.push({ url: bestUrl, type: "video", ext: ".mp4", title });
        }
      }

      const photos = Array.isArray(tweet?.media?.photos) ? tweet.media.photos : [];
      for (const p of photos) {
        if (typeof p?.url === "string" && p.url.startsWith("http")) {
          candidates.push({ url: p.url, type: "image", ext: ".jpg", title });
        }
      }

      const vxExtended = Array.isArray(data?.media_extended) ? data.media_extended : [];
      if (candidates.length === 0) {
        for (const item of vxExtended) {
          if (typeof item?.url === "string" && item.url.startsWith("http")) {
            candidates.push({
              url: item.url,
              type: item.type === "video" || item.type === "gif" ? "video" : "image",
              ext: item.type === "video" || item.type === "gif" ? ".mp4" : ".jpg",
              title,
            });
          }
        }
      }

      if (candidates.length > 0) {
        return { platform: "x", title, candidates };
      }
    } catch {
      // try next mirror
    }
  }
  return null;
}

export async function extractInstagramEmbedMedia(targetUrl: string): Promise<PlatformExtractionResult | null> {
  const m = targetUrl.match(/instagram\.com\/(?:p|reel|reels|tv)\/([A-Za-z0-9_-]+)/i);
  if (!m) return null;
  const shortcode = m[1];
  const isReel = /\/reels?\//i.test(targetUrl);
  const candidates: ExtractedMediaCandidate[] = [];
  const seen = new Set<string>();
  let title = "Instagram Media";

  const embedUrls = [
    `https://www.instagram.com/${isReel ? "reel" : "p"}/${shortcode}/embed/captioned/`,
    `https://www.instagram.com/p/${shortcode}/embed/`,
  ];

  // Try public SSR crawler first on main post page (unlocks CDN mp4/images cleanly when embed is gated),
  // then embed/captioned endpoints.
  const probes: Array<{ url: string; headers: Record<string, string> }> = [
    { url: `https://www.instagram.com/${isReel ? "reel" : "p"}/${shortcode}/`, headers: { "User-Agent": META_CRAWLER_UA, Accept: "text/html,application/xhtml+xml" } },
    ...embedUrls.map((u) => ({
      url: u,
      headers: { Accept: "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", Referer: "https://www.instagram.com/" },
    })),
  ];

  for (const probe of probes) {
    const page = await safeFetchText(probe.url, probe.headers);
    if (!page || page.status >= 400) continue;
    const html = page.text;

    const captionMatch = html.match(/class=["']Caption["'][^>]*>([\s\S]{1,400}?)<\/div>/i);
    const ogTitle = html.match(/<meta[^>]+property=["']og:title["'][^>]+content=["']([^"']+)["']/i)?.[1];
    if (captionMatch?.[1]) {
      const cleaned = captionMatch[1].replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").trim();
      if (cleaned) title = cleaned.slice(0, 150);
    } else if (ogTitle?.trim()) {
      title = decodeJsonEscapedUrl(ogTitle).slice(0, 150) || title;
    }

    for (const vm of html.matchAll(/"video_url"\s*:\s*"([^"]+)"/g)) {
      const u = decodeJsonEscapedUrl(vm[1]);
      if (u.startsWith("http") && !isLikelyStaticBrandLogo(u) && !seen.has(u)) {
        seen.add(u);
        candidates.push({ url: u, type: "video", ext: ".mp4", title });
      }
    }

    for (const vsrc of html.matchAll(/<video[^>]+src=["']([^"']+)["']/gi)) {
      const u = decodeJsonEscapedUrl(vsrc[1]);
      if (u.startsWith("http") && !isLikelyStaticBrandLogo(u) && !seen.has(u)) {
        seen.add(u);
        candidates.push({ url: u, type: "video", ext: ".mp4", title });
      }
    }

    for (const mp4m of html.matchAll(/https?:\\?\/\\?\/[^"'\s<>\\]*(?:cdninstagram|fbcdn)\.net[^"'\s<>\\]*\.mp4[^"'\s<>\\]*/gi)) {
      const u = decodeJsonEscapedUrl(mp4m[0]);
      if (u.startsWith("http") && !isLikelyStaticBrandLogo(u) && !seen.has(u)) {
        seen.add(u);
        candidates.push({ url: u, type: "video", ext: ".mp4", title });
      }
    }

    if (candidates.some((c) => c.type === "video")) {
      return { platform: "instagram", title, candidates };
    }

    if (!isReel && candidates.length === 0) {
      for (const im of html.matchAll(/"display_url"\s*:\s*"([^"]+)"/g)) {
        const u = decodeJsonEscapedUrl(im[1]);
        if (u.startsWith("http") && !isLikelyStaticBrandLogo(u) && !seen.has(u)) {
          seen.add(u);
          candidates.push({ url: u, type: "image", ext: ".jpg", title });
        }
      }
      const ogImg = html.match(/<meta[^>]+property=["']og:image(?::secure_url)?["'][^>]+content=["']([^"']+)["']/i)?.[1];
      if (candidates.length === 0 && ogImg) {
        const u = decodeJsonEscapedUrl(ogImg);
        if (u.startsWith("http") && !isLikelyStaticBrandLogo(u) && !seen.has(u)) {
          seen.add(u);
          candidates.push({ url: u, type: "image", ext: ".jpg", title });
        }
      }
    }
  }
  if (candidates.length > 0 && (!isReel || candidates.some((c) => c.type === "video"))) {
    return { platform: "instagram", title, candidates };
  }
  return null;
}

export async function extractFacebookPublicMedia(targetUrl: string): Promise<PlatformExtractionResult | null> {
  const probes: Array<{ url: string; headers: Record<string, string> }> = [
    { url: targetUrl, headers: { Accept: "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8" } },
    { url: targetUrl, headers: { "User-Agent": META_CRAWLER_UA, Accept: "text/html,application/xhtml+xml" } },
    {
      url: `https://www.facebook.com/plugins/video.php?href=${encodeURIComponent(targetUrl)}&show_text=0`,
      headers: { Accept: "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8" },
    },
  ];

  const candidates: ExtractedMediaCandidate[] = [];
  const seen = new Set<string>();
  let title = "Facebook Video";

  for (const probe of probes) {
    const page = await safeFetchText(probe.url, probe.headers);
    if (!page || page.status >= 400) continue;
    const html = page.text;

    const ogTitle = html.match(/<meta[^>]+property=["']og:title["'][^>]+content=["']([^"']+)["']/i)?.[1];
    if (ogTitle?.trim()) title = decodeJsonEscapedUrl(ogTitle).slice(0, 150);

    const patterns = [
      /"browser_native_hd_url"\s*:\s*"([^"]+)"/g,
      /"playable_url_quality_hd"\s*:\s*"([^"]+)"/g,
      /hd_src_no_ratelimit\s*:\s*"([^"]+)"/g,
      /hd_src\s*:\s*"([^"]+)"/g,
      /"browser_native_sd_url"\s*:\s*"([^"]+)"/g,
      /"playable_url"\s*:\s*"([^"]+)"/g,
      /sd_src\s*:\s*"([^"]+)"/g,
      /<meta[^>]+property=["']og:video(?::secure_url|:url)?["'][^>]+content=["']([^"']+)["']/gi,
      /https?:\\?\/\\?\/video[^"'\s<>\\]*fbcdn\.net\/[^"'\s<>\\]+/gi,
    ];
    for (const re of patterns) {
      for (const m of html.matchAll(re)) {
        const u = decodeJsonEscapedUrl(m[1] ?? m[0]);
        if (u.startsWith("http") && !isLikelyStaticBrandLogo(u) && !seen.has(u)) {
          seen.add(u);
          candidates.push({ url: u, type: "video", ext: ".mp4", title });
        }
      }
      if (candidates.length > 0) break;
    }

    if (candidates.length > 0) {
      return { platform: "facebook", title, candidates };
    }
  }
  return null;
}

export async function extractLinkedInPublicMedia(targetUrl: string): Promise<PlatformExtractionResult | null> {
  const page = await safeFetchText(targetUrl, {
    Accept: "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
  });
  if (!page || page.status >= 400) {
    return {
      platform: "linkedin",
      title: "LinkedIn Media",
      candidates: [],
      requiresAuth: page?.status === 401 || page?.status === 403 || page?.status === 999,
    };
  }

  const html = page.text;
  const candidates: ExtractedMediaCandidate[] = [];
  const seen = new Set<string>();
  let title =
    decodeJsonEscapedUrl(
      html.match(/<meta[^>]+property=["']og:title["'][^>]+content=["']([^"']+)["']/i)?.[1] ||
        html.match(/<title[^>]*>([^<]+)<\/title>/i)?.[1] ||
        "LinkedIn Post",
    ).slice(0, 150) || "LinkedIn Post";

  // LinkedIn SSR embeds JSON list inside data-sources attribute on <video> elements.
  for (const dm of html.matchAll(/data-sources=["'](\[[^\]]+\])["']/gi)) {
    const rawJson = dm[1]
      .replace(/&quot;/g, '"')
      .replace(/&amp;/g, "&")
      .replace(/&#39;/g, "'");
    try {
      const arr = JSON.parse(rawJson);
      if (Array.isArray(arr)) {
        const sorted = arr
          .filter((s: any) => typeof s?.src === "string" && s.src.startsWith("http"))
          .sort((a: any, b: any) => Number(b?.data?.bitrate || b?.bitrate || 0) - Number(a?.data?.bitrate || a?.bitrate || 0));
        for (const s of sorted.slice(0, 1)) {
          if (!seen.has(s.src)) {
            seen.add(s.src);
            candidates.push({ url: s.src, type: "video", ext: ".mp4", title });
          }
        }
      }
    } catch {}
  }

  for (const m of html.matchAll(/(?:contentUrl|"url"|property=["']og:video(?::secure_url)?["'][^>]+content=)["']?(https?:\/\/[^"'\\\s<]*dms\.licdn\.com[^"'\\\s<]+)/gi)) {
    const u = decodeJsonEscapedUrl(m[1]);
    if (u.startsWith("http") && (u.includes("/vid/") || u.includes(".mp4")) && !seen.has(u)) {
      seen.add(u);
      candidates.push({ url: u, type: "video", ext: ".mp4", title });
    }
  }

  if (candidates.length === 0) {
    const ogImg = html.match(/<meta[^>]+property=["']og:image["'][^>]+content=["']([^"']+)["']/i)?.[1];
    if (ogImg) {
      const u = decodeJsonEscapedUrl(ogImg);
      if (u.startsWith("http") && !isLikelyStaticBrandLogo(u)) {
        candidates.push({ url: u, type: "image", ext: ".jpg", title });
      }
    }
  }

  return {
    platform: "linkedin",
    title,
    candidates,
    requiresAuth: html.includes("authwall") && candidates.length === 0,
  };
}

export async function extractTikTokPublicMedia(targetUrl: string): Promise<PlatformExtractionResult | null> {
  const page = await safeFetchText(targetUrl, {
    Accept: "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
    Referer: "https://www.tiktok.com/",
  });
  if (!page || page.status >= 400) return null;
  const html = page.text;
  const m = html.match(/<script[^>]+id=["']__UNIVERSAL_DATA_FOR_REHYDRATION__["'][^>]*>([\s\S]*?)<\/script>/i);
  if (!m?.[1]) return null;
  try {
    const data = JSON.parse(m[1]);
    const item = data?.["__DEFAULT_SCOPE__"]?.["webapp.video-detail"]?.itemInfo?.itemStruct;
    if (!item) return null;
    const title = String(item.desc || "TikTok Video").slice(0, 150);
    const candidates: ExtractedMediaCandidate[] = [];
    const playUrl = item?.video?.downloadAddr || item?.video?.playAddr;
    if (typeof playUrl === "string" && playUrl.startsWith("http")) {
      candidates.push({
        url: playUrl,
        type: "video",
        ext: ".mp4",
        title,
        headers: {
          Referer: "https://www.tiktok.com/",
          "User-Agent": DESKTOP_UA,
          ...(page.cookieHeader ? { Cookie: page.cookieHeader } : {}),
        },
      });
    }
    const imgs = item?.imagePost?.images;
    if (Array.isArray(imgs)) {
      for (const img of imgs) {
        const u = img?.imageURL?.urlList?.[0];
        if (typeof u === "string" && u.startsWith("http")) {
          candidates.push({ url: u, type: "image", ext: ".jpg", title });
        }
      }
    }
    if (candidates.length > 0) {
      return { platform: "tiktok", title, candidates };
    }
  } catch {}
  return null;
}

export async function extractYouTubeInnertubeFallback(targetUrl: string): Promise<PlatformExtractionResult | null> {
  const videoId = extractYouTubeVideoId(targetUrl);
  if (!videoId) return null;

  const clientConfigs = [
    {
      client: {
        clientName: "IOS",
        clientVersion: "20.10.4",
        deviceMake: "Apple",
        deviceModel: "iPhone16,2",
        osName: "iOS",
        osVersion: "18.3.2",
        hl: "en",
        gl: "US",
      },
      ua: "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
    },
    {
      client: {
        clientName: "ANDROID_VR",
        clientVersion: "1.60.19",
        androidSdkVersion: 32,
        osName: "Android",
        osVersion: "12L",
        hl: "en",
        gl: "US",
      },
      ua: "com.google.android.apps.youtube.vr.oculus/1.60.19 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip",
    },
    {
      client: {
        clientName: "TVHTML5",
        clientVersion: "7.20250312.16.00",
        hl: "en",
        gl: "US",
      },
      ua: DESKTOP_UA,
    },
  ];

  for (const cfg of clientConfigs) {
    try {
      const resp = await fetch("https://www.youtube.com/youtubei/v1/player?prettyPrint=false", {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "User-Agent": cfg.ua,
        },
        body: JSON.stringify({
          videoId,
          context: { client: cfg.client },
        }),
        signal: AbortSignal.timeout(10_000),
      });
      if (!resp.ok) continue;
      const data: any = await resp.json().catch(() => null);
      if (data?.playabilityStatus?.status !== "OK") continue;
      const title = String(data?.videoDetails?.title || "YouTube Video").slice(0, 150);
      const adaptive: any[] = Array.isArray(data?.streamingData?.adaptiveFormats) ? data.streamingData.adaptiveFormats : [];
      const muxed: any[] = Array.isArray(data?.streamingData?.formats) ? data.streamingData.formats : [];

      const candidates: ExtractedMediaCandidate[] = [];
      const bestAudio = adaptive
        .filter((f) => String(f?.mimeType || "").includes("audio/mp4") && typeof f?.url === "string")
        .sort((a, b) => Number(b?.bitrate || 0) - Number(a?.bitrate || 0))[0];
      const bestVideo1080 = adaptive
        .filter((f) => {
          const mime = String(f?.mimeType || "");
          const w = Number(f?.width || 0);
          const h = Number(f?.height || 0);
          const shortEdge = Math.min(w, h);
          return mime.includes("video/mp4") && typeof f?.url === "string" && shortEdge > 0 && shortEdge <= 1080;
        })
        .sort((a, b) => {
          const edgeDiff = Math.min(Number(b?.width || 0), Number(b?.height || 0)) - Math.min(Number(a?.width || 0), Number(a?.height || 0));
          return edgeDiff !== 0 ? edgeDiff : Number(b?.bitrate || 0) - Number(a?.bitrate || 0);
        })[0];

      if (bestVideo1080?.url && bestAudio?.url) {
        candidates.push({ url: bestVideo1080.url, type: "video", ext: ".mp4", title, headers: { "User-Agent": cfg.ua } });
        candidates.push({ url: bestAudio.url, type: "audio", ext: ".m4a", title, headers: { "User-Agent": cfg.ua } });
      } else {
        const bestMuxed = muxed
          .filter((f) => typeof f?.url === "string")
          .sort((a, b) => Number(b?.height || 0) - Number(a?.height || 0))[0];
        if (bestMuxed?.url) {
          candidates.push({ url: bestMuxed.url, type: "video", ext: ".mp4", title, headers: { "User-Agent": cfg.ua } });
        } else if (bestAudio?.url) {
          candidates.push({ url: bestAudio.url, type: "audio", ext: ".m4a", title, headers: { "User-Agent": cfg.ua } });
        }
      }

      if (candidates.length > 0) {
        return { platform: "youtube", title, candidates };
      }
    } catch {}
  }
  return null;
}

export async function extractThreadsPublicMedia(targetUrl: string): Promise<PlatformExtractionResult | null> {
  const canonical = targetUrl.replace(/threads\.net/i, "threads.com");
  const candidates: ExtractedMediaCandidate[] = [];
  const seen = new Set<string>();
  let title = "Threads Post";

  const probes: Array<{ url: string; headers: Record<string, string> }> = [
    { url: canonical, headers: { "User-Agent": META_CRAWLER_UA, Accept: "text/html,application/xhtml+xml" } },
    { url: canonical, headers: { "User-Agent": DESKTOP_UA, Accept: "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8" } },
  ];
  for (const probe of probes) {
    const page = await safeFetchText(probe.url, probe.headers);
    if (!page || page.status >= 400) continue;
    const html = page.text;

    const ogTitle = html.match(/<meta[^>]+property=["']og:title["'][^>]+content=["']([^"']+)["']/i)?.[1];
    if (ogTitle?.trim()) title = decodeJsonEscapedUrl(ogTitle).slice(0, 150) || title;

    for (const vm of html.matchAll(/<meta[^>]+property=["']og:video(?::secure_url|:url)?["'][^>]+content=["']([^"']+)["']/gi)) {
      const u = decodeJsonEscapedUrl(vm[1]);
      if (u.startsWith("http") && !isLikelyStaticBrandLogo(u) && !seen.has(u)) {
        seen.add(u);
        candidates.push({ url: u, type: "video", ext: ".mp4", title });
      }
    }
    for (const mp4m of html.matchAll(/https?:\\?\/\\?\/[^"'\s<>\\]*(?:cdninstagram|fbcdn)\.net[^"'\s<>\\]*\.mp4[^"'\s<>\\]*/gi)) {
      const u = decodeJsonEscapedUrl(mp4m[0]);
      if (u.startsWith("http") && !isLikelyStaticBrandLogo(u) && !seen.has(u)) {
        seen.add(u);
        candidates.push({ url: u, type: "video", ext: ".mp4", title });
      }
    }

    if (candidates.length === 0) {
      for (const im of html.matchAll(/<meta[^>]+property=["']og:image(?::secure_url)?["'][^>]+content=["']([^"']+)["']/gi)) {
        const u = decodeJsonEscapedUrl(im[1]);
        if (u.startsWith("http") && !isLikelyStaticBrandLogo(u) && !seen.has(u)) {
          seen.add(u);
          candidates.push({ url: u, type: "image", ext: ".jpg", title });
        }
      }
    }

    if (candidates.length > 0) {
      return { platform: "threads", title, candidates };
    }
  }
  return null;
}

export async function extractSnapchatPublicMedia(targetUrl: string): Promise<PlatformExtractionResult | null> {
  const candidates: ExtractedMediaCandidate[] = [];
  const seen = new Set<string>();
  let title = "Snapchat Spotlight";

  const page = await safeFetchText(targetUrl, {
    Accept: "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
  });
  if (!page || page.status >= 400) return null;
  const html = page.text;

  const ogTitle = html.match(/<meta[^>]+property=["']og:title["'][^>]+content=["']([^"']+)["']/i)?.[1];
  if (ogTitle?.trim()) title = decodeJsonEscapedUrl(ogTitle).slice(0, 150) || title;

  for (const re of [
    /<meta[^>]+property=["']og:video(?::secure_url|:url)?["'][^>]+content=["']([^"']+)["']/gi,
    /<meta[^>]+name=["']twitter:player:stream["'][^>]+content=["']([^"']+)["']/gi,
    /https?:\/\/[^"'\s<>]*sc-cdn\.net\/y\/[^"'\s<>]*\.IRZXSOY[^"'\s<>]*/gi,
  ]) {
    for (const m of html.matchAll(re)) {
      const u = decodeJsonEscapedUrl(m[1] ?? m[0]);
      if (u.startsWith("http") && !isLikelyStaticBrandLogo(u) && !seen.has(u)) {
        seen.add(u);
        candidates.push({ url: u, type: "video", ext: ".mp4", title });
      }
    }
  }

  if (candidates.length === 0) {
    const ogImg = html.match(/<meta[^>]+property=["']og:image["'][^>]+content=["']([^"']+)["']/i)?.[1];
    if (ogImg) {
      const u = decodeJsonEscapedUrl(ogImg);
      if (u.startsWith("http") && !isLikelyStaticBrandLogo(u)) {
        candidates.push({ url: u, type: "image", ext: ".jpg", title });
      }
    }
  }

  return candidates.length > 0 ? { platform: "snapchat", title, candidates } : null;
}

export async function extractByPlatformFallback(targetUrl: string): Promise<PlatformExtractionResult | null> {
  const lower = targetUrl.toLowerCase();
  const social = detectPlatform(targetUrl);

  if (social === "x" || lower.includes("twitter.com") || lower.includes("x.com")) {
    return extractTwitterFxMedia(targetUrl);
  }
  if (social === "instagram") {
    return extractInstagramEmbedMedia(targetUrl);
  }
  if (social === "facebook") {
    return extractFacebookPublicMedia(targetUrl);
  }
  if (social === "linkedin") {
    return extractLinkedInPublicMedia(targetUrl);
  }
  if (social === "tiktok" || lower.includes("tiktok.com")) {
    return extractTikTokPublicMedia(targetUrl);
  }
  if (social === "threads" || lower.includes("threads.net") || lower.includes("threads.com")) {
    return extractThreadsPublicMedia(targetUrl);
  }
  if (social === "snapchat" || lower.includes("snapchat.com")) {
    return extractSnapchatPublicMedia(targetUrl);
  }
  if (social === "youtube") {
    return extractYouTubeInnertubeFallback(targetUrl);
  }
  return null;
}

