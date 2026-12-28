import dns from "dns/promises";
import net from "net";
import { URL } from "url";

export type SocialPlatform =
  | "youtube"
  | "instagram"
  | "facebook"
  | "linkedin"
  | "tiktok"
  | "x"
  | "threads"
  | "snapchat"
  | "unknown";
export type SocialFormat = "reel" | "video" | "carousel" | "text_post" | "image" | "unknown";

const PRIVATE_HOST_REGEX =
  /^(localhost|.*\.localhost|.*\.local|.*\.internal|127\.|10\.|172\.(1[6-9]|2[0-9]|3[0-1])\.|192\.168\.|169\.254\.|0\.|::1|fc|fd|fe80:)/i;

const SHORTENER_HOSTS = new Set([
  "lnkd.in",
  "fb.watch",
  "youtu.be",
  "ig.me",
  "vm.tiktok.com",
  "vt.tiktok.com",
  "t.snapchat.com",
  "bit.ly",
  "tinyurl.com",
  "t.co",
]);

const PLATFORM_HOST_SUFFIXES: Array<[SocialPlatform, string[]]> = [
  ["youtube", ["youtube.com", "youtu.be", "youtube-nocookie.com"]],
  ["instagram", ["instagram.com", "instagr.am", "ig.me"]],
  ["facebook", ["facebook.com", "fb.watch", "fb.com"]],
  ["linkedin", ["linkedin.com", "lnkd.in"]],
  ["tiktok", ["tiktok.com", "vm.tiktok.com", "vt.tiktok.com"]],
  ["x", ["x.com", "twitter.com", "mobile.twitter.com", "fxtwitter.com", "vxtwitter.com"]],
  ["threads", ["threads.net", "threads.com"]],
  ["snapchat", ["snapchat.com", "t.snapchat.com", "story.snapchat.com"]],
];

export function isPrivateIp(ip: string): boolean {
  const family = net.isIP(ip);
  if (family === 4) {
    const parts = ip.split(".").map(Number);
    if (parts.length !== 4 || parts.some((n) => Number.isNaN(n))) return true;
    const [a, b] = parts;
    if (a === 0 || a === 10 || a === 127) return true;
    if (a === 169 && b === 254) return true;
    if (a === 172 && b >= 16 && b <= 31) return true;
    if (a === 192 && b === 168) return true;
    if (a === 100 && b >= 64 && b <= 127) return true; // CGNAT
    return false;
  }
  if (family === 6) {
    const lower = ip.toLowerCase();
    if (lower === "::1" || lower === "::") return true;
    if (lower.startsWith("fc") || lower.startsWith("fd") || lower.startsWith("fe80:")) return true;
    const v4Mapped = lower.match(/::ffff:(\d+\.\d+\.\d+\.\d+)$/);
    if (v4Mapped) return isPrivateIp(v4Mapped[1]);
    return false;
  }
  return true;
}

export async function assertSafePublicUrl(rawUrl: string): Promise<URL> {
  const parsed = new URL(rawUrl);
  if (parsed.protocol !== "http:" && parsed.protocol !== "https:") {
    throw new Error("Only http and https URLs are allowed.");
  }
  const host = parsed.hostname.toLowerCase();
  if (!host || PRIVATE_HOST_REGEX.test(host)) {
    throw new Error("Private or internal hostnames are blocked.");
  }
  if (net.isIP(host)) {
    if (isPrivateIp(host)) throw new Error("Private or loopback IP addresses are blocked.");
    return parsed;
  }
  const records = await dns.lookup(host, { all: true, verbatim: true }).catch(() => []);
  if (!records.length) {
    // Allow DNS resolution failures for unit tests or offline mock URLs? No — callers catch safely.
    throw new Error(`Unable to resolve host '${host}'.`);
  }
  for (const r of records) {
    if (isPrivateIp(r.address)) {
      throw new Error(`Host '${host}' resolved to a private IP and was blocked.`);
    }
  }
  return parsed;
}

/** Pulls the first http(s) URL from raw OS share text (e.g., LinkedIn/YouTube share snippets). */
export function extractFirstUrl(text?: string | null): string | null {
  if (!text) return null;
  const match = text.match(/https?:\/\/[^\s<>"')\]}]+/i);
  if (!match) return null;
  return match[0].replace(/[.,;!?]+$/, "");
}

export function detectPlatform(url?: string | null, sharedText?: string | null): SocialPlatform {
  const hay = `${url || ""} ${sharedText || ""}`.toLowerCase();
  if (url) {
    try {
      const host = new URL(url).hostname.toLowerCase();
      for (const [platform, suffixes] of PLATFORM_HOST_SUFFIXES) {
        if (suffixes.some((s) => host === s || host.endsWith(`.${s}`))) {
          return platform;
        }
      }
    } catch {
      // fall through to text hint
    }
  }
  if (hay.includes("youtube.com") || hay.includes("youtu.be") || hay.includes("youtube shorts")) return "youtube";
  if (hay.includes("instagram.com") || hay.includes("ig.me")) return "instagram";
  if (hay.includes("facebook.com") || hay.includes("fb.watch")) return "facebook";
  if (hay.includes("linkedin.com") || hay.includes("lnkd.in")) return "linkedin";
  if (hay.includes("tiktok.com")) return "tiktok";
  if (hay.includes("x.com") || hay.includes("twitter.com")) return "x";
  if (hay.includes("threads.net") || hay.includes("threads.com")) return "threads";
  if (hay.includes("snapchat.com")) return "snapchat";
  return "unknown";
}

export function detectFormatHint(params: {
  url?: string | null;
  mimeTypes?: string[];
  fileCount?: number;
  hasText?: boolean;
}): SocialFormat {
  const u = (params.url || "").toLowerCase();
  const mimes = (params.mimeTypes || []).map((m) => m.toLowerCase());
  if (mimes.some((m) => m.includes("pdf"))) return "carousel";
  if (mimes.filter((m) => m.startsWith("image/")).length >= 2) return "carousel";
  if (mimes.some((m) => m.startsWith("video/"))) return "reel";
  if (mimes.some((m) => m.startsWith("image/"))) return "image";

  if (/\/reels?\//i.test(u) || /\/shorts\//i.test(u) || /fb\.watch/i.test(u)) return "reel";
  if (/watch\?v=|\/video\/|\/embed\/|youtu\.be\//i.test(u)) return "video";
  if (/\/p\//i.test(u) && /instagram/i.test(u)) return "carousel";
  if (/linkedin\.com\/(posts|feed\/update)/i.test(u)) return params.hasText ? "text_post" : "unknown";
  if (params.hasText && !u) return "text_post";
  return "unknown";
}

export function extractYouTubeVideoId(raw?: string | null): string | null {
  const s = String(raw ?? "").trim();
  if (!s) return null;
  if (/^[A-Za-z0-9_-]{11}$/.test(s)) return s;
  try {
    const u = new URL(s);
    const host = u.hostname.toLowerCase();
    if (host === "youtu.be" || host.endsWith(".youtu.be")) {
      const id = u.pathname.replace(/^\/+/, "").split("/")[0];
      return /^[A-Za-z0-9_-]{11}$/.test(id) ? id : null;
    }
    if (host === "youtube.com" || host.endsWith(".youtube.com")) {
      const v = u.searchParams.get("v");
      if (v && /^[A-Za-z0-9_-]{11}$/.test(v)) return v;
      const segs = u.pathname.split("/").filter(Boolean);
      const marker = segs.findIndex((p) => p === "shorts" || p === "embed" || p === "live");
      if (marker >= 0 && segs[marker + 1] && /^[A-Za-z0-9_-]{11}$/.test(segs[marker + 1])) return segs[marker + 1];
    }
  } catch {
    return null;
  }
  return null;
}

/**
 * Unrolls shorteners / share redirects (lnkd.in, fb.watch, facebook.com/share/r/..., instagram.com/share/...)
 * with strict DNS/IP SSRF verification on EVERY redirect hop.
 */
export async function resolveSocialUrl(rawUrl: string, maxHops = 5): Promise<string> {
  let current = rawUrl.trim();
  for (let hop = 0; hop < maxHops; hop++) {
    const parsed = await assertSafePublicUrl(current);
    const host = parsed.hostname.toLowerCase();
    const shouldFollow =
      SHORTENER_HOSTS.has(host) ||
      /\/share\//i.test(parsed.pathname) ||
      hop > 0;
    if (!shouldFollow) return current;

    try {
      const resp = await fetch(current, {
        method: "GET",
        redirect: "manual",
        headers: { "User-Agent": "Mozilla/5.0 (compatible; TrimqaBot/1.0)" },
        signal: AbortSignal.timeout(5000),
      });
      const loc = resp.headers.get("location");
      if (resp.status >= 300 && resp.status < 400 && loc) {
        current = new URL(loc, current).toString();
        continue;
      }
      return current;
    } catch {
      return current;
    }
  }
  await assertSafePublicUrl(current);
  return current;
}

export interface OpenGraphMeta {
  title?: string;
  description?: string;
  image?: string;
  siteName?: string;
  author?: string;
  videoUrl?: string;
}

function decodeHtmlEntities(s: string): string {
  return s
    .replace(/&amp;/g, "&")
    .replace(/&lt;/g, "<")
    .replace(/&gt;/g, ">")
    .replace(/&quot;/g, '"')
    .replace(/&#39;/g, "'")
    .replace(/&#x([0-9a-f]+);/gi, (_, h) => String.fromCharCode(parseInt(h, 16)))
    .replace(/&#(\d+);/g, (_, d) => String.fromCharCode(parseInt(d, 10)));
}

export async function fetchOpenGraphMeta(rawUrl: string): Promise<OpenGraphMeta> {
  try {
    await assertSafePublicUrl(rawUrl);
    const resp = await fetch(rawUrl, {
      method: "GET",
      redirect: "manual",
      headers: {
        "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Safari/537.36",
        "Accept": "text/html,application/xhtml+xml",
      },
      signal: AbortSignal.timeout(6000),
    });
    if (!resp.ok) return {};
    const html = (await resp.text()).slice(0, 512 * 1024);

    const pickMeta = (name: string): string | undefined => {
      const re = new RegExp(
        `<meta[^>]+(?:property|name)=["']${name}["'][^>]+content=["']([^"']+)["']|<meta[^>]+content=["']([^"']+)["'][^>]+(?:property|name)=["']${name}["']`,
        "i"
      );
      const m = html.match(re);
      const val = (m?.[1] || m?.[2] || "").trim();
      return val ? decodeHtmlEntities(val) : undefined;
    };

    const titleTag = html.match(/<title[^>]*>([^<]+)<\/title>/i)?.[1]?.trim();
    return {
      title: pickMeta("og:title") || pickMeta("twitter:title") || (titleTag ? decodeHtmlEntities(titleTag) : undefined),
      description: pickMeta("og:description") || pickMeta("description") || pickMeta("twitter:description"),
      image: pickMeta("og:image") || pickMeta("twitter:image"),
      siteName: pickMeta("og:site_name"),
      author: pickMeta("author") || pickMeta("twitter:creator"),
      videoUrl: pickMeta("og:video:secure_url") || pickMeta("og:video:url") || pickMeta("og:video"),
    };
  } catch {
    return {};
  }
}

/** Optional zero-cost self-hosted Cobalt API fallback (configured via COBALT_API_URL env var). */
export async function fetchViaCobalt(
  targetUrl: string,
  options: { audioOnly?: boolean } = {}
): Promise<{ url: string; filename?: string } | null> {
  const endpoint = (process.env.COBALT_API_URL || "").trim().replace(/\/+$/, "");
  if (!endpoint) return null;
  try {
    await assertSafePublicUrl(endpoint);
    const resp = await fetch(endpoint, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "Accept": "application/json",
        ...(process.env.COBALT_API_KEY ? { Authorization: `Api-Key ${process.env.COBALT_API_KEY}` } : {}),
      },
      body: JSON.stringify({
        url: targetUrl,
        videoQuality: "720",
        downloadMode: options.audioOnly ? "audio" : "auto",
      }),
      signal: AbortSignal.timeout(15_000),
    });
    if (!resp.ok) return null;
    const data: any = await resp.json().catch(() => null);
    if (data && (data.status === "tunnel" || data.status === "redirect") && typeof data.url === "string") {
      return { url: data.url, filename: typeof data.filename === "string" ? data.filename : undefined };
    }
    return null;
  } catch {
    return null;
  }
}
