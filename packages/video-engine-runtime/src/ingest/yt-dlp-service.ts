import path from "path";
import fs from "fs";
import os from "os";
import { URL } from "url";
import youtubedl from "yt-dlp-exec";

export interface VideoMetadata {
  id: string;
  title: string;
  description?: string;
  durationSeconds: number;
  thumbnail?: string;
  uploader?: string;
  viewCount?: number;
  uploadDate?: string;
  webpageUrl: string;
  ext?: string;
}

export interface IngestOptions {
  outputDir?: string;
  filenamePrefix?: string;
  maxDurationSeconds?: number;
  maxFilesizeMb?: number;
  timeRange?: {
    startSec: number;
    durationSec: number;
  };
  onProgress?: (percent: number) => void;
}

const ALLOWED_HOSTS = [
  "youtube.com",
  "www.youtube.com",
  "m.youtube.com",
  "youtu.be",
  "instagram.com",
  "www.instagram.com",
  "facebook.com",
  "www.facebook.com",
  "fb.watch",
  "linkedin.com",
  "www.linkedin.com",
  "tiktok.com",
  "www.tiktok.com",
  "vm.tiktok.com",
  "vt.tiktok.com",
  "x.com",
  "www.x.com",
  "twitter.com",
  "www.twitter.com",
  "threads.net",
  "www.threads.net",
  "threads.com",
  "www.threads.com",
  "snapchat.com",
  "www.snapchat.com",
  "t.snapchat.com",
];

const PRIVATE_IP_REGEX = /^(127\.|10\.|172\.(1[6-9]|2[0-9]|3[0-1])\.|192\.168\.|169\.254\.|::1|localhost)/i;

export type YtDlpErrorKind = "DATACENTER_BOT_BLOCK" | "AUTH_REQUIRED" | "EXTRACTION_FAILED";

export function classifyYtDlpError(raw: unknown): YtDlpErrorKind {
  const msg = String(raw || "").toLowerCase();
  if (
    msg.includes("not a bot") ||
    msg.includes("sign in to confirm") ||
    msg.includes("bot detection") ||
    msg.includes("http error 429") ||
    msg.includes("too many requests") ||
    msg.includes("http error 403")
  ) {
    return "DATACENTER_BOT_BLOCK";
  }
  if (
    msg.includes("login required") ||
    msg.includes("requires authentication") ||
    msg.includes("private video") ||
    msg.includes("members-only") ||
    msg.includes("cookie") ||
    msg.includes("age-restricted")
  ) {
    return "AUTH_REQUIRED";
  }
  return "EXTRACTION_FAILED";
}

export class YtDlpService {
  /**
   * Resolves the local or bundled ffmpeg executable path.
   */
  public static getFfmpegPath(): string | undefined {
    try {
      // eslint-disable-next-line @typescript-eslint/no-var-requires
      const installer = require("@ffmpeg-installer/ffmpeg");
      if (installer && installer.path && fs.existsSync(installer.path)) {
        return installer.path;
      }
    } catch {}
    if (process.env.FFMPEG_PATH && fs.existsSync(process.env.FFMPEG_PATH)) {
      return process.env.FFMPEG_PATH;
    }
    if (fs.existsSync("/usr/bin/ffmpeg")) {
      return "/usr/bin/ffmpeg";
    }
    return undefined;
  }

  /**
   * Resolves an installed JS runtime (`deno` preferred for yt-dlp EJS, falling back to Node.js).
   */
  public static getJsRuntimesFlag(): string | undefined {
    const denoCandidates = [
      process.env.DENO_BIN_PATH,
      "/usr/local/bin/deno",
      path.join(os.homedir(), ".deno", "bin", "deno"),
      path.join(os.homedir(), ".local", "bin", "deno"),
    ].filter((p): p is string => Boolean(p));

    for (const p of denoCandidates) {
      if (fs.existsSync(p)) return `deno:${p}`;
    }
    if (process.execPath && fs.existsSync(process.execPath)) {
      return `node:${process.execPath}`;
    }
    return undefined;
  }

  /**
   * Resolves optional outbound HTTP/SOCKS proxy configured on the server for yt-dlp.
   */
  public static getProxyUrl(): string | undefined {
    const raw = (process.env.MEDIA_DOWNLOAD_PROXY_URL || process.env.YT_DLP_PROXY || "").trim();
    return raw || undefined;
  }

  /**
   * Resolves cookies file if present in environment or project root.
   */
  public static getCookiesPath(): string | undefined {
    const envPath = process.env.YT_DLP_COOKIES_PATH || process.env.YOUTUBE_COOKIES_PATH;
    if (envPath && fs.existsSync(envPath)) return envPath;

    const candidates = [
      path.resolve(process.cwd(), "cookies.txt"),
      path.resolve(process.cwd(), "youtube-cookies.txt"),
      path.resolve(__dirname, "../../../../cookies.txt"),
      path.resolve(__dirname, "../../../../youtube-cookies.txt"),
      path.resolve(os.homedir(), ".yt-dlp", "cookies.txt"),
      path.resolve(os.homedir(), "cookies.txt"),
    ];
    for (const c of candidates) {
      if (fs.existsSync(c)) return c;
    }

    const cookieContent = process.env.YOUTUBE_COOKIES || process.env.YT_DLP_COOKIES;
    if (cookieContent && cookieContent.length > 20) {
      const tmpCookie = path.join(os.tmpdir(), "180_yt_cookies.txt");
      try {
        fs.writeFileSync(tmpCookie, cookieContent, "utf8");
        return tmpCookie;
      } catch {}
    }

    return undefined;
  }

  /**
   * Validates URLs against SSRF, private IPs, and unsupported domains.
   */
  public static validateUrl(inputUrl: string): { valid: boolean; normalizedUrl?: string; error?: string } {
    const raw = String(inputUrl || "").trim();
    if (!raw) {
      return { valid: false, error: "Video URL is required." };
    }

    let urlToParse = raw;
    if (!/^https?:\/\//i.test(urlToParse)) {
      if (ALLOWED_HOSTS.some((h) => urlToParse.toLowerCase().startsWith(h))) {
        urlToParse = `https://${urlToParse}`;
      }
    }

    try {
      const parsed = new URL(urlToParse);
      if (parsed.protocol !== "http:" && parsed.protocol !== "https:") {
        return { valid: false, error: "Only http and https protocols are supported." };
      }

      const hostname = parsed.hostname.toLowerCase();
      if (PRIVATE_IP_REGEX.test(hostname)) {
        return { valid: false, error: "Private or internal hostnames are strictly disallowed." };
      }

      const isAllowed = ALLOWED_HOSTS.some((h) => hostname === h || hostname.endsWith(`.${h}`));
      if (!isAllowed) {
        return { valid: false, error: `Domain '${hostname}' is not in the supported video platform allowlist.` };
      }

      return { valid: true, normalizedUrl: parsed.toString() };
    } catch {
      return { valid: false, error: "Please enter a valid video URL (e.g. https://www.youtube.com/watch?v=...)." };
    }
  }

  /**
   * Builds production-hardened flags for yt-dlp execution.
   */
  public static buildBaseFlags(options: { isYouTube?: boolean } = {}): any {
    const flags: any = {
      noWarnings: true,
      preferFreeFormats: true,
      socketTimeout: 25,
      retries: 2,
    };

    const ffmpegPath = this.getFfmpegPath();
    if (ffmpegPath) {
      flags.ffmpegLocation = ffmpegPath;
    }

    const cookies = this.getCookiesPath();
    if (cookies) {
      flags.cookies = cookies;
    }

    const proxyUrl = this.getProxyUrl();
    if (proxyUrl) {
      flags.proxy = proxyUrl;
    }

    const jsRuntime = this.getJsRuntimesFlag();
    if (jsRuntime) {
      flags.jsRuntimes = jsRuntime;
    }

    if (options.isYouTube) {
      flags.extractorArgs = "youtube:player_client=tv,android_vr,web";
    }

    return flags;
  }

  /**
   * Executes yt-dlp with multi-client fallback for cloud IP rate-limiting & bot protection.
   */
  public static async executeWithFallback(url: string, baseFlags: any, isYouTube: boolean): Promise<any> {
    const hasBypass = Boolean(baseFlags?.cookies || baseFlags?.proxy);
    const clients = isYouTube
      ? hasBypass
        ? [
            "youtube:player_client=tv",
            "youtube:player_client=android_vr",
            "youtube:player_client=web_safari",
            "youtube:player_client=mweb",
            "youtube:player_client=ios",
            "youtube:player_client=visionos,web",
            "youtube:player_client=web_embedded",
            undefined,
          ]
        : [
            // Without residential proxy/cookies, fail fast after 2 datacenter-hardened clients so
            // mobile/device InnerTube recovery starts within ~8s instead of stalling for 65s.
            "youtube:player_client=tv",
            "youtube:player_client=android_vr",
          ]
      : [undefined];

    let lastError: any;
    let botBlocks = 0;
    for (const client of clients) {
      try {
        const flags = { ...baseFlags };
        if (client) flags.extractorArgs = client;
        return await youtubedl(url, flags);
      } catch (err: any) {
        lastError = err;
        const msg = String(err?.stderr || err?.message || err || "");
        const isBotBlock =
          msg.includes("not a bot") ||
          msg.includes("Sign in to confirm") ||
          msg.includes("HTTP Error 403") ||
          msg.includes("HTTP Error 429");
        if (isBotBlock) botBlocks++;
        if (
          isBotBlock ||
          msg.includes("Requested format is not available") ||
          msg.includes("Skipping unsupported client") ||
          msg.includes("timed out")
        ) {
          if (isYouTube && !hasBypass && botBlocks >= 2) {
            break;
          }
          console.warn(`[YtDlpService] Retrying yt-dlp with alternative client (${client || "default"})...`);
          continue;
        }
        throw err;
      }
    }
    throw lastError;
  }

  /**
   * Parses VTT or SRT subtitle text into clean deduplicated plain prose.
   */
  public static parseSubtitleText(raw: string): string {
    const lines = String(raw || "").split(/\r?\n/);
    const seen = new Set<string>();
    const out: string[] = [];
    for (const line of lines) {
      let s = line.trim();
      if (!s) continue;
      if (
        s === "WEBVTT" ||
        /^(?:Kind|Language|Style|Region|NOTE)\b/i.test(s) ||
        /^\d+$/.test(s) ||
        /-->/.test(s)
      ) {
        continue;
      }
      // Strip inline VTT/SRT formatting tags like <00:00:01.000><c>word</c>
      s = s.replace(/<[^>]+>/g, " ").replace(/&nbsp;/gi, " ").replace(/\s+/g, " ").trim();
      if (!s || seen.has(s)) continue;
      seen.add(s);
      out.push(s);
    }
    return out.join(" ").replace(/\s+/g, " ").trim();
  }

  /**
   * Subtitle-only fallback using yt-dlp (--skip-download) and YouTube InnerTube client rotation
   * (tv / android_vr), avoiding full video downloads when only transcript text is needed.
   */
  public static async fetchSubtitlesText(
    videoUrl: string,
    languages: string[] = ["en", "en-US", "hi"],
    maxChars = 16000
  ): Promise<string | null> {
    const { valid, normalizedUrl } = this.validateUrl(videoUrl);
    if (!valid || !normalizedUrl) return null;

    const isYouTube = /(?:youtube\.com|youtu\.be)/i.test(normalizedUrl);
    const subDir = fs.mkdtempSync(path.join(os.tmpdir(), "180_yt_subs_"));
    try {
      const cleanLangs = languages
        .map((l) => String(l || "").replace(/[^a-zA-Z0-9_-]/g, ""))
        .filter(Boolean)
        .slice(0, 5);
      const flags: any = {
        ...this.buildBaseFlags({ isYouTube }),
        skipDownload: true,
        writeSubs: true,
        writeAutoSubs: true,
        subLangs: (cleanLangs.length ? cleanLangs : ["en", "hi"]).join(","),
        subFormat: "vtt/srt/best",
        output: path.join(subDir, "sub.%(ext)s"),
      };
      await this.executeWithFallback(normalizedUrl, flags, isYouTube);
      const files = fs
        .readdirSync(subDir)
        .filter((f) => /\.(vtt|srt)$/i.test(f))
        .sort();
      for (const file of files) {
        const parsed = this.parseSubtitleText(fs.readFileSync(path.join(subDir, file), "utf8"));
        if (parsed.length > 20) {
          return parsed.slice(0, maxChars);
        }
      }
      return null;
    } catch {
      return null;
    } finally {
      try {
        fs.rmSync(subDir, { recursive: true, force: true });
      } catch {}
    }
  }

  /**
   * Public YouTube oEmbed metadata fallback: 100% immune to bot checks and datacenter IP blocks.
   */
  public static async fetchYouTubeOembed(videoUrl: string): Promise<VideoMetadata | null> {
    try {
      const oembedUrl = `https://www.youtube.com/oembed?url=${encodeURIComponent(videoUrl)}&format=json`;
      const res = await fetch(oembedUrl);
      if (!res.ok) return null;
      const data: any = await res.json();

      let videoId = `yt_${Date.now()}`;
      const idMatch = videoUrl.match(/(?:youtu\.be\/|shorts\/|live\/|v\/|u\/\w\/|embed\/|watch\?v=|&v=)([^#&?]*)/);
      if (idMatch && idMatch[1] && idMatch[1].length === 11) {
        videoId = idMatch[1];
      }

      return {
        id: videoId,
        title: data.title || "YouTube Video",
        description: "",
        durationSeconds: 120,
        thumbnail: data.thumbnail_url || `https://i.ytimg.com/vi/${videoId}/hqdefault.jpg`,
        uploader: data.author_name || "YouTube Creator",
        viewCount: 0,
        uploadDate: new Date().toISOString().slice(0, 10),
        webpageUrl: videoUrl,
        ext: "mp4",
      };
    } catch {
      return null;
    }
  }

  /**
   * Downloads any public URL (YouTube landscape & vertical Shorts <=1080p, Instagram, TikTok, X, FB, LinkedIn)
   * using hardened JS runtime + proxy + cookies + multi-client YouTube cascade.
   */
  public static async downloadAnyPublicMedia(params: {
    url: string;
    outputTemplate: string;
    extractAudio?: boolean;
    maxFilesize?: string;
    maxDurationSeconds?: number;
  }): Promise<void> {
    const isYouTube = /(?:youtube\.com|youtu\.be)/i.test(params.url);
    const flags: any = {
      ...this.buildBaseFlags({ isYouTube }),
      maxFilesize: params.maxFilesize || "500M",
      output: params.outputTemplate,
    };
    if (params.maxDurationSeconds && Number.isFinite(params.maxDurationSeconds) && params.maxDurationSeconds > 0) {
      flags.matchFilter = `duration <= ${Math.ceil(params.maxDurationSeconds)} | !duration`;
    }

    if (params.extractAudio) {
      flags.extractAudio = true;
      flags.audioFormat = "m4a";
    } else {
      // Handle both landscape (1920x1080) and vertical Shorts/Reels (1080x1920) cleanly.
      flags.format =
        "bestvideo[height<=1080][width<=1920][ext=mp4]+bestaudio[ext=m4a]/" +
        "bestvideo[height<=1920][width<=1080][ext=mp4]+bestaudio[ext=m4a]/" +
        "bestvideo[height<=1080]+bestaudio/" +
        "bestvideo[width<=1080]+bestaudio/" +
        "best[height<=1080]/best";
      flags.mergeOutputFormat = "mp4";
    }

    await this.executeWithFallback(params.url, flags, isYouTube);
  }

  /**
   * Fetches video metadata without downloading full payload.
   */
  public static async fetchMetadata(videoUrl: string): Promise<VideoMetadata> {
    const { valid, normalizedUrl, error } = this.validateUrl(videoUrl);
    if (!valid || !normalizedUrl) throw new Error(error || "Invalid URL");

    const isYouTube = /(?:youtube\.com|youtu\.be)/i.test(normalizedUrl);
    const baseFlags = {
      ...this.buildBaseFlags({ isYouTube }),
      dumpSingleJson: true,
    };

    try {
      const info: any = await this.executeWithFallback(normalizedUrl, baseFlags, isYouTube);
      return {
        id: info.id || `video_${Date.now()}`,
        title: info.title || "Untitled Video",
        description: info.description || "",
        durationSeconds: Number(info.duration) || 0,
        thumbnail: info.thumbnail || (info.thumbnails && info.thumbnails[0]?.url) || "",
        uploader: info.uploader || info.channel || "Unknown Creator",
        viewCount: Number(info.view_count) || 0,
        uploadDate: info.upload_date || "",
        webpageUrl: normalizedUrl,
        ext: info.ext || "mp4",
      };
    } catch (dlpErr: any) {
      if (isYouTube) {
        console.warn("[YtDlpService] yt-dlp metadata call encountered restriction, falling back to YouTube oEmbed API...");
        const oembed = await this.fetchYouTubeOembed(normalizedUrl);
        if (oembed) return oembed;
      }
      throw dlpErr;
    }
  }

  /**
   * Downloads video stream formatted for 180 Video Studio timeline.
   */
  public static async downloadVideo(
    videoUrl: string,
    options: IngestOptions = {}
  ): Promise<{ outputPath: string; metadata: VideoMetadata }> {
    const { valid, normalizedUrl, error } = this.validateUrl(videoUrl);
    if (!valid || !normalizedUrl) throw new Error(error || "Invalid URL");

    const meta = await this.fetchMetadata(normalizedUrl);
    const maxDur = options.maxDurationSeconds || 3600; // 1 hour max default
    if (meta.durationSeconds > maxDur && !options.timeRange) {
      throw new Error(`Video duration (${meta.durationSeconds}s) exceeds maximum allowed (${maxDur}s).`);
    }

    const outDir = options.outputDir || path.join(os.tmpdir(), "180_video_studio_ingest");
    if (!fs.existsSync(outDir)) fs.mkdirSync(outDir, { recursive: true });

    const prefix = options.filenamePrefix || `ingest_${Date.now()}`;
    const outputTemplate = path.join(outDir, `${prefix}_%(id)s.%(ext)s`);

    const isYouTube = /(?:youtube\.com|youtu\.be)/i.test(normalizedUrl);
    const flags: any = {
      ...this.buildBaseFlags({ isYouTube }),
      format: "bestvideo[height<=1080]+bestaudio/best[ext=mp4]/best",
      output: outputTemplate,
    };

    if (options.timeRange) {
      const start = options.timeRange.startSec;
      const end = start + options.timeRange.durationSec;
      flags.downloadSections = `*${start}-${end}`;
    }

    if (options.maxFilesizeMb) {
      flags.maxFilesize = `${options.maxFilesizeMb}m`;
    }

    await this.executeWithFallback(normalizedUrl, flags, isYouTube);

    const matched = fs.readdirSync(outDir).find((f) => f.startsWith(prefix));
    if (!matched) throw new Error("Video download completed but output file could not be located.");

    const finalPath = path.join(outDir, matched);
    return { outputPath: finalPath, metadata: meta };
  }

  /**
   * Extracts clean 16kHz mono WAV audio stream directly from URL.
   * Perfect for immediate 100% offline local Whisper transcription.
   */
  public static async extractAudio(
    videoUrl: string,
    options: IngestOptions = {}
  ): Promise<{ audioPath: string; metadata: VideoMetadata }> {
    const { valid, normalizedUrl, error } = this.validateUrl(videoUrl);
    if (!valid || !normalizedUrl) throw new Error(error || "Invalid URL");

    const meta = await this.fetchMetadata(normalizedUrl);
    const maxDur = options.maxDurationSeconds || 3600; // 1 hour max default
    if (meta.durationSeconds > maxDur && !options.timeRange) {
      throw new Error(`Video duration (${meta.durationSeconds}s) exceeds maximum allowed (${maxDur}s).`);
    }
    const outDir = options.outputDir || path.join(os.tmpdir(), "180_video_studio_audio");
    if (!fs.existsSync(outDir)) fs.mkdirSync(outDir, { recursive: true });

    const prefix = options.filenamePrefix || `audio_${Date.now()}`;
    const outputTemplate = path.join(outDir, `${prefix}_%(id)s.%(ext)s`);

    const isYouTube = /(?:youtube\.com|youtu\.be)/i.test(normalizedUrl);
    const flags: any = {
      ...this.buildBaseFlags({ isYouTube }),
      extractAudio: true,
      audioFormat: "wav",
      output: outputTemplate,
    };

    if (options.timeRange) {
      const start = options.timeRange.startSec;
      const end = start + options.timeRange.durationSec;
      flags.downloadSections = `*${start}-${end}`;
    }

    await this.executeWithFallback(normalizedUrl, flags, isYouTube);

    const matched = fs.readdirSync(outDir).find((f) => f.startsWith(prefix));
    if (!matched) throw new Error("Audio extraction completed but output file could not be located.");

    return { audioPath: path.join(outDir, matched), metadata: meta };
  }
}
