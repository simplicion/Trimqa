import fs from "fs";
import os from "os";
import path from "path";
import crypto from "crypto";
import {
  YtDlpService,
  assertSafePublicUrl,
  detectPlatform,
  extractByPlatformFallback,
  extractFirstUrl,
  extractYouTubeVideoId,
  fetchOpenGraphMeta,
  fetchViaCobalt,
  resolveSocialUrl,
} from "@workspace/video-engine-runtime";
import { createTrendWorkerClientFromEnv } from "@workspace/ai/research";
import type { ResolvedIdeaInputContext } from "@workspace/social-media";
import {
  downloadBoundedMedia,
  fetchYouTubeTranscriptViaWorker,
  transcribeWithExistingPipeline,
} from "./extractor.service";

function cleanSearchTopic(title: string, extractedText: string, platform: string): string {
  const base = (title || extractedText.split(/[\n.!?]+/)[0] || "")
    .replace(/https?:\/\/\S+/gi, "")
    .replace(/\s+/g, " ")
    .trim();
  if (!base) return platform !== "unknown" ? `${platform} content trends` : "";
  return base.slice(0, 120);
}

/**
 * Extracts text/transcript context from any public URL pasted into Trend Lab -> Repurpose Long Content.
 * Reuses Trimqa's existing trend-worker (/youtube-transcript, /fetch), yt-dlp, OpenGraph, embed extractors,
 * Cobalt, and STT pipeline without introducing external services or duplicate logic.
 */
export async function extractUrlIdeaContext(params: {
  input: string;
  userId: string;
}): Promise<ResolvedIdeaInputContext | null> {
  const rawUrl = extractFirstUrl(params.input);
  if (!rawUrl) return null;

  let canonicalUrl = rawUrl;
  try {
    await assertSafePublicUrl(rawUrl);
    canonicalUrl = await resolveSocialUrl(rawUrl);
    await assertSafePublicUrl(canonicalUrl);
  } catch (err: any) {
    const msg = String(err?.message || err || "");
    if (/disallowed|private|loopback|metadata|blocked|ssrf|protocol|unsafe|invalid/i.test(msg)) {
      throw new Error(`Unsafe or disallowed URL: ${msg}`);
    }
    canonicalUrl = rawUrl;
  }

  const platform = detectPlatform(canonicalUrl, params.input);
  const warnings: string[] = [];
  const extractors: string[] = [];
  let title = "";
  let extractedText = "";
  let localVideoPath: string | null = null;
  const tempDir = path.join(os.tmpdir(), "trimqa-idea-url", crypto.randomUUID().slice(0, 12));

  try {
    // 1) YouTube fast path: oEmbed + youtube-transcript-api via trend-worker
    if (platform === "youtube") {
      const ytId = extractYouTubeVideoId(canonicalUrl);
      const [oembed, workerTranscript] = await Promise.all([
        YtDlpService.fetchYouTubeOembed(canonicalUrl).catch(() => null),
        ytId ? fetchYouTubeTranscriptViaWorker(ytId) : Promise.resolve(null),
      ]);
      if (oembed?.title) {
        title = oembed.title;
        extractors.push("youtube_oembed");
      }
      if (workerTranscript) {
        extractedText = workerTranscript;
        extractors.push("youtube_transcript_api");
      } else {
        const subText = await YtDlpService.fetchSubtitlesText(canonicalUrl).catch(() => null);
        if (subText) {
          extractedText = subText;
          extractors.push("yt_dlp_subs");
        }
      }
    }

    // 2) Web articles, blogs, docs, or text-heavy social links (X/LinkedIn/Threads): trend-worker /fetch
    const trendWorker = createTrendWorkerClientFromEnv();
    const shouldFetchPage =
      platform === "unknown" ||
      platform === "linkedin" ||
      platform === "x" ||
      platform === "threads" ||
      (!extractedText && platform !== "youtube");

    if (trendWorker && shouldFetchPage) {
      try {
        const res = await trendWorker.fetchPages([canonicalUrl]);
        const page = res?.pages?.[0];
        if (page?.ok) {
          if (page.title && !title) title = page.title;
          if (page.markdown?.trim()) {
            extractedText = extractedText
              ? `${extractedText}\n\n${page.markdown.trim()}`
              : page.markdown.trim();
            extractors.push(page.rendered ? "trend_worker_browser" : "trend_worker_fetch");
          }
        } else if (page?.error) {
          warnings.push(page.error);
        }
      } catch (err: any) {
        warnings.push(String(err?.message || err).slice(0, 120));
      }
    }

    // 3) OpenGraph metadata fallback (always lightweight & safe for IG/FB/LinkedIn/Articles)
    if (!title || extractedText.length < 160) {
      const og = await fetchOpenGraphMeta(canonicalUrl).catch(() => null);
      if (og?.title && !title) title = og.title;
      if (og?.description?.trim()) {
        const desc = og.description.trim();
        if (!extractedText.includes(desc)) {
          extractedText = extractedText ? `${desc}\n\n${extractedText}` : desc;
          extractors.push("opengraph");
        }
      }
    }

    // 4) Social / video media fallback when transcript/page text is still missing/thin
    // Skip heavy yt-dlp fallback when YouTube captions were already extracted via transcript/subs.
    const hasYouTubeTranscript =
      platform === "youtube" &&
      (extractors.includes("youtube_transcript_api") || extractors.includes("yt_dlp_subs"));
    const needsVideoFallback =
      !hasYouTubeTranscript &&
      extractedText.trim().length < 180 &&
      platform !== "linkedin" &&
      (platform !== "unknown" || /\.(mp4|mov|webm)(\?|$)/i.test(canonicalUrl));

    if (needsVideoFallback) {
      const val = YtDlpService.validateUrl(canonicalUrl);
      if (val.valid && val.normalizedUrl) {
        try {
          const meta = await YtDlpService.fetchMetadata(val.normalizedUrl);
          if (meta.title && !title) title = meta.title;
          if (meta.description?.trim() && !extractedText.includes(meta.description.trim())) {
            extractedText = extractedText
              ? `${extractedText}\n\n${meta.description.trim()}`
              : meta.description.trim();
            extractors.push("yt_dlp_meta");
          }
        } catch (err: any) {
          warnings.push(String(err?.message || err).slice(0, 120));
        }

        if (extractedText.trim().length < 180) {
          fs.mkdirSync(tempDir, { recursive: true });
          try {
            const dl = await YtDlpService.downloadVideo(val.normalizedUrl, {
              outputDir: tempDir,
              maxDurationSeconds: 240,
              maxFilesizeMb: 120,
            });
            localVideoPath = dl.outputPath;
            extractors.push("yt_dlp_video");
          } catch {
            const cobalt = await fetchViaCobalt(val.normalizedUrl).catch(() => null);
            if (cobalt?.url) {
              try {
                const dst = path.join(tempDir, "cobalt_media.mp4");
                if (await downloadBoundedMedia(cobalt.url, dst)) {
                  localVideoPath = dst;
                  extractors.push("cobalt_video");
                }
              } catch {}
            }
          }
        }
      }

      if (!localVideoPath && extractedText.trim().length < 180) {
        try {
          const fb = await extractByPlatformFallback(canonicalUrl);
          const firstVideo = fb?.candidates?.find((c) => c.type === "video");
          if (firstVideo) {
            const dst = path.join(tempDir, `embed_media${firstVideo.ext || ".mp4"}`);
            if (await downloadBoundedMedia(firstVideo.url, dst, { headers: firstVideo.headers || {} })) {
              localVideoPath = dst;
              extractors.push(`${fb?.platform || "embed"}_fallback`);
            }
          }
        } catch {}
      }

      if (localVideoPath) {
        const stt = await transcribeWithExistingPipeline(localVideoPath, params.userId);
        if (stt?.trim()) {
          extractedText = extractedText ? `${stt.trim()}\n\n${extractedText}` : stt.trim();
          extractors.push("stt_pipeline");
        }
      }
    }

    const cleanText = extractedText.trim();
    const cleanTitle = title.trim();
    return {
      url: rawUrl,
      canonicalUrl,
      platform: platform === "unknown" ? "web" : platform,
      title: cleanTitle,
      extractedText: cleanText,
      searchTopic: cleanSearchTopic(cleanTitle, cleanText, platform),
      extractorUsed: extractors.length ? extractors.join("+") : "none",
      warning: !cleanText && !cleanTitle ? warnings[0] || "The link did not return readable text or captions." : null,
    };
  } finally {
    try {
      fs.rmSync(tempDir, { recursive: true, force: true });
    } catch {}
  }
}
