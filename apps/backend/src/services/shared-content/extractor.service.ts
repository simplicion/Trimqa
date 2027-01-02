import { execFile } from "child_process";
import fs from "fs";
import os from "os";
import path from "path";
import { promisify } from "util";
import {
  YtDlpService,
  assertSafePublicUrl,
  detectFormatHint,
  detectPlatform,
  extractByPlatformFallback,
  extractFirstUrl,
  extractYouTubeVideoId,
  fetchOpenGraphMeta,
  fetchViaCobalt,
  resolveSocialUrl,
  type SocialFormat,
  type SocialPlatform,
} from "@workspace/video-engine-runtime";
import { sampleKeyframes, analyzeVisuals, type VisualAnalysisResult } from "./visual-analyzer.service";

const execFileAsync = promisify(execFile);

export interface UploadedSharedFile {
  path: string;
  originalname: string;
  mimetype: string;
  size: number;
}

export interface ExtractedSharedContent {
  sourcePlatform: SocialPlatform;
  sourceFormat: SocialFormat;
  sourceUrl: string | null;
  canonicalUrl: string | null;
  rawSharedText: string | null;
  title: string;
  authorHandle: string | null;
  thumbnailUrl: string | null;
  durationSec: number | null;
  transcript: string;
  slideTexts: string[];
  visual: VisualAnalysisResult;
  extractionNotes: string[];
}

export async function fetchYouTubeTranscriptViaWorker(videoId: string): Promise<string | null> {
  const workerUrl = (process.env.TREND_WORKER_URL || "http://127.0.0.1:4010").replace(/\/+$/, "");
  const secret = process.env.TREND_WORKER_SECRET || "";
  try {
    const resp = await fetch(`${workerUrl}/youtube-transcript`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        ...(secret ? { "X-Worker-Secret": secret } : {}),
      },
      body: JSON.stringify({ videoIdOrUrl: videoId }),
      signal: AbortSignal.timeout(15_000),
    });
    if (!resp.ok) return null;
    const data: any = await resp.json().catch(() => null);
    if (typeof data?.text === "string" && data.text.trim()) return data.text.trim();
    if (typeof data?.transcript === "string" && data.transcript.trim()) return data.transcript.trim();
    if (Array.isArray(data?.segments)) {
      const joined = data.segments.map((s: any) => String(s?.text || "").trim()).filter(Boolean).join(" ");
      return joined || null;
    }
    return null;
  } catch {
    return null;
  }
}

async function extractPdfSlides(pdfPath: string, outDir: string): Promise<{ texts: string[]; imagePaths: string[] }> {
  const texts: string[] = [];
  const imagePaths: string[] = [];
  fs.mkdirSync(outDir, { recursive: true });
  try {
    const { stdout } = await execFileAsync("pdftotext", ["-layout", pdfPath, "-"], { timeout: 15_000 });
    const pages = stdout.split("\f").map((p) => p.trim()).filter(Boolean);
    texts.push(...pages.slice(0, 15));
  } catch {
    // pdftotext optional; fall back cleanly
  }
  try {
    await execFileAsync("pdftoppm", ["-jpeg", "-r", "96", "-l", "12", pdfPath, path.join(outDir, "slide")], {
      timeout: 25_000,
    });
    const imgs = fs
      .readdirSync(outDir)
      .filter((f) => f.startsWith("slide") && /\.(jpg|jpeg|png)$/i.test(f))
      .sort()
      .map((f) => path.join(outDir, f));
    imagePaths.push(...imgs);
  } catch {
    // pdftoppm optional
  }
  return { texts, imagePaths };
}

/**
 * Streams a remote media URL to disk with strict byte cap and SSRF validation.
 * Returns true when downloaded cleanly within limits, false otherwise.
 */
export async function downloadBoundedMedia(
  url: string,
  dstPath: string,
  options: { headers?: Record<string, string>; maxBytes?: number; timeoutMs?: number } = {}
): Promise<boolean> {
  const maxBytes = options.maxBytes ?? 120 * 1024 * 1024;
  await assertSafePublicUrl(url);
  const resp = await fetch(url, {
    headers: options.headers || {},
    redirect: "manual",
    signal: AbortSignal.timeout(options.timeoutMs ?? 25_000),
  });
  if (!resp.ok || !resp.body) {
    await resp.body?.cancel().catch(() => {});
    return false;
  }
  const cl = Number(resp.headers.get("content-length") || 0);
  if (Number.isFinite(cl) && cl > maxBytes) {
    await resp.body.cancel().catch(() => {});
    return false;
  }
  fs.mkdirSync(path.dirname(dstPath), { recursive: true });
  const reader = resp.body.getReader();
  const out = fs.createWriteStream(dstPath);
  let total = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      if (value) {
        total += value.byteLength;
        if (total > maxBytes) {
          await reader.cancel().catch(() => {});
          throw new Error("MEDIA_FILE_TOO_LARGE");
        }
        out.write(value);
      }
    }
    await new Promise<void>((res, rej) => {
      out.end(res);
      out.once("error", rej);
    });
    return total > 1024;
  } catch {
    out.destroy();
    if (fs.existsSync(dstPath)) fs.unlinkSync(dstPath);
    return false;
  }
}

export async function transcribeWithExistingPipeline(audioOrVideoPath: string, userId?: string): Promise<string | null> {
  // 1) Lightweight cloud STT failover (Groq -> OpenAI -> Gemini) via existing media-transcription.ts
  const mp3Path = `${audioOrVideoPath}.${Date.now()}.stt.mp3`;
  try {
    const ffmpegBin = YtDlpService.getFfmpegPath() || "ffmpeg";
    await execFileAsync(ffmpegBin, ["-y", "-i", audioOrVideoPath, "-vn", "-ac", "1", "-ar", "16000", "-b:a", "48k", mp3Path], {
      timeout: 30_000,
    });
    if (fs.existsSync(mp3Path) && fs.statSync(mp3Path).size > 256 && fs.statSync(mp3Path).size <= 24 * 1024 * 1024) {
      const { transcribeAudioBuffer } = await import("../../api/v1/media-editor/media-transcription");
      const res = await transcribeAudioBuffer(fs.readFileSync(mp3Path), "shared_audio.mp3", "audio/mpeg");
      if (res?.text?.trim()) return res.text.trim();
    }
  } catch {
    // Fall back to local Whisper if configured
  } finally {
    try {
      fs.rmSync(mp3Path, { force: true });
    } catch {}
  }

  // 2) Local on-device/server Whisper fallback via MediaTranscriber
  try {
    const { MediaTranscriber } = await import("@workspace/ai");
    if (MediaTranscriber?.transcribe) {
      const r = await MediaTranscriber.transcribe(audioOrVideoPath, { userId });
      if (!r.transcriptionFailed && r.fullTranscript?.trim()) return r.fullTranscript.trim();
    }
  } catch {
    // No STT backend available
  }
  return null;
}

export async function extractSharedContent(params: {
  userId: string;
  itemId: string;
  rawUrl?: string | null;
  rawSharedText?: string | null;
  sourceHint?: SocialPlatform;
  formatHint?: SocialFormat;
  uploadedFiles?: UploadedSharedFile[];
}): Promise<ExtractedSharedContent> {
  const tempDir = path.join(os.tmpdir(), "trimqa-shared", params.itemId);
  const framesDir = path.join(tempDir, "frames");
  fs.mkdirSync(tempDir, { recursive: true });
  const notes: string[] = [];

  try {
    const files = params.uploadedFiles || [];
    const rawSharedText = (params.rawSharedText || "").trim() || null;
    const candidateUrl = (params.rawUrl || "").trim() || extractFirstUrl(rawSharedText);
    let canonicalUrl: string | null = candidateUrl;

    if (candidateUrl) {
      try {
        await assertSafePublicUrl(candidateUrl);
        canonicalUrl = await resolveSocialUrl(candidateUrl);
        await assertSafePublicUrl(canonicalUrl);
      } catch (err: any) {
        const msg = String(err?.message || err);
        if (/disallowed|private|loopback|metadata|blocked|ssrf|protocol|unsafe|invalid/i.test(msg)) {
          throw new Error(`Unsafe or disallowed shared URL: ${msg}`);
        }
        notes.push(`URL redirect check warning: ${msg}`);
        canonicalUrl = candidateUrl;
      }
    }

    const platform =
      params.sourceHint && params.sourceHint !== "unknown"
        ? params.sourceHint
        : detectPlatform(canonicalUrl, rawSharedText);
    let format =
      params.formatHint && params.formatHint !== "unknown"
        ? params.formatHint
        : detectFormatHint({
            url: canonicalUrl,
            mimeTypes: files.map((f) => f.mimetype),
            fileCount: files.length,
            hasText: Boolean(rawSharedText),
          });

    let title = "";
    let authorHandle: string | null = null;
    let thumbnailUrl: string | null = null;
    let durationSec: number | null = null;
    let transcript = "";
    const slideTexts: string[] = [];
    let localVideoPath: string | null = null;
    const localImagePaths: string[] = [];

    // Tier 3: Direct uploaded files from OS Share Sheet (video, images, PDF carousel)
    for (const f of files) {
      const mime = f.mimetype.toLowerCase();
      if (mime.startsWith("video/") && !localVideoPath) {
        localVideoPath = f.path;
        notes.push(`Using directly shared video (${f.originalname})`);
      } else if (mime.startsWith("image/")) {
        localImagePaths.push(f.path);
      } else if (mime.includes("pdf")) {
        const pdf = await extractPdfSlides(f.path, path.join(tempDir, "pdf"));
        slideTexts.push(...pdf.texts);
        localImagePaths.push(...pdf.imagePaths);
        format = "carousel";
        notes.push(`Extracted ${pdf.texts.length} PDF slide texts / ${pdf.imagePaths.length} slide images`);
      }
    }

    // Tier 1: Platform-native zero-block metadata & transcripts
    if (canonicalUrl) {
      if (platform === "youtube") {
        const ytId = extractYouTubeVideoId(canonicalUrl);
        const oembed = await YtDlpService.fetchYouTubeOembed(canonicalUrl);
        if (oembed) {
          title = oembed.title || title;
          authorHandle = oembed.uploader || authorHandle;
          thumbnailUrl = oembed.thumbnail || thumbnailUrl;
          durationSec = oembed.durationSeconds || durationSec;
          notes.push("Loaded YouTube oEmbed metadata");
        }
        if (ytId) {
          const wt = await fetchYouTubeTranscriptViaWorker(ytId);
          if (wt) {
            transcript = wt;
            notes.push("Loaded transcript from trend-worker");
          } else {
            const subText = await YtDlpService.fetchSubtitlesText(canonicalUrl).catch(() => null);
            if (subText) {
              transcript = subText;
              notes.push("Loaded subtitles via yt-dlp InnerTube fallback");
            }
          }
        }
      }

      // OpenGraph fallback for IG / FB / LinkedIn / YouTube
      if (!title || !thumbnailUrl || !transcript) {
        const og = await fetchOpenGraphMeta(canonicalUrl);
        if (og.title && !title) title = og.title;
        if (og.image && !thumbnailUrl) thumbnailUrl = og.image;
        if (og.author && !authorHandle) authorHandle = og.author;
        if (og.description && !transcript && platform !== "youtube") {
          slideTexts.push(og.description);
        }
      }

      // Tier 2: yt-dlp / optional Cobalt download for full audio/video when not uploaded directly
      if (!localVideoPath && localImagePaths.length === 0 && platform !== "linkedin") {
        const val = YtDlpService.validateUrl(canonicalUrl);
        if (val.valid && val.normalizedUrl) {
          try {
            const meta = await YtDlpService.fetchMetadata(val.normalizedUrl);
            title = meta.title || title;
            authorHandle = meta.uploader || authorHandle;
            thumbnailUrl = meta.thumbnail || thumbnailUrl;
            if (meta.durationSeconds) durationSec = meta.durationSeconds;
            if (meta.description && slideTexts.length === 0) slideTexts.push(meta.description);
          } catch (err: any) {
            notes.push(`yt-dlp metadata skipped: ${String(err?.message || err).slice(0, 140)}`);
          }

          try {
            const dl = await YtDlpService.downloadVideo(val.normalizedUrl, {
              outputDir: tempDir,
              maxDurationSeconds: 240,
              maxFilesizeMb: 120,
            });
            localVideoPath = dl.outputPath;
            notes.push("Downloaded media via yt-dlp");
          } catch {
            const cobalt = await fetchViaCobalt(val.normalizedUrl);
            if (cobalt?.url) {
              try {
                const dst = path.join(tempDir, "cobalt_media.mp4");
                if (await downloadBoundedMedia(cobalt.url, dst)) {
                  localVideoPath = dst;
                  notes.push("Downloaded media via Cobalt fallback");
                }
              } catch {
                // graceful fallback to text/metadata
              }
            }
          }
        }

        // Fallback to direct embed/public extractors (Instagram embed, Facebook HD, LinkedIn data-sources, TikTok)
        if (!localVideoPath && localImagePaths.length === 0) {
          try {
            const fb = await extractByPlatformFallback(canonicalUrl);
            const firstVideo = fb?.candidates?.find((c) => c.type === "video");
            if (firstVideo) {
              const dst = path.join(tempDir, `embed_media${firstVideo.ext || ".mp4"}`);
              if (await downloadBoundedMedia(firstVideo.url, dst, { headers: firstVideo.headers || {} })) {
                localVideoPath = dst;
                notes.push(`Downloaded media via ${fb?.platform} embed extractor`);
              }
            }
          } catch {}
        }
      }
    }

    if (rawSharedText && !slideTexts.includes(rawSharedText)) {
      if (!transcript && (format === "text_post" || platform === "linkedin")) {
        transcript = rawSharedText;
      } else {
        slideTexts.unshift(rawSharedText);
      }
    }

    // Audio transcription fallback when we have local video but no native transcript yet
    if (!transcript && localVideoPath) {
      const stt = await transcribeWithExistingPipeline(localVideoPath, params.userId);
      if (stt) {
        transcript = stt;
        notes.push("Transcribed audio via STT pipeline");
      }
    }

    if (!title) {
      const firstLine = (transcript || slideTexts[0] || rawSharedText || "").split(/\n+/)[0]?.trim() || "";
      title = firstLine ? firstLine.slice(0, 110) : `Shared ${platform === "unknown" ? "content" : platform} ${format.replace("_", " ")}`;
    }
    if (format === "unknown") {
      format = localVideoPath ? "reel" : localImagePaths.length >= 2 ? "carousel" : "text_post";
    }

    // Extract keyframes & run VisualUnderstandingProvider (auto | gemini | openai | bridge | off)
    const frames = await sampleKeyframes({
      mediaPath: localVideoPath,
      imagePaths: localImagePaths,
      outDir: framesDir,
      durationSec: durationSec ?? 30,
      maxFrames: 12,
    });

    const visual = await analyzeVisuals({
      userId: params.userId,
      itemId: params.itemId,
      frames,
      contextNote: `${platform} ${format}: ${title}`,
    });

    return {
      sourcePlatform: platform,
      sourceFormat: format,
      sourceUrl: candidateUrl,
      canonicalUrl,
      rawSharedText,
      title,
      authorHandle,
      thumbnailUrl,
      durationSec,
      transcript,
      slideTexts,
      visual,
      extractionNotes: notes,
    };
  } finally {
    // Always wipe temp video/audio/frame files to protect EC2 disk & user privacy.
    // (In bridge mode, frames are already copied into uploads/shared-bridge/<itemId> until injected/reaped.)
    try {
      fs.rmSync(tempDir, { recursive: true, force: true });
    } catch {}
  }
}
