import multer from "multer";
import crypto from "crypto";

const storage = multer.diskStorage({
  destination: (req, file, cb) => {
    const dir = path.resolve(process.cwd(), "uploads", "auto-shorts");
    if (!fs.existsSync(dir)) fs.mkdirSync(dir, { recursive: true });
    cb(null, dir);
  },
  filename: (req, file, cb) => {
    const ext = path.extname(file.originalname) || ".mp4";
    const name = `upload_${Date.now()}_${crypto.randomUUID().slice(0, 8)}${ext}`;
    cb(null, name);
  },
});

export const videoUploadMiddleware = multer({
  storage,
  limits: { fileSize: 500 * 1024 * 1024 }, // 500MB
}).single("video");

export async function ingestUploadHandler(req: Request, res: Response) {
  const file = (req as any).file;
  if (!file) {
    return res.status(400).json({ success: false, error: "VIDEO_FILE_REQUIRED", message: "Upload a video file as multipart field 'video'." });
  }

  const relUrl = `/uploads/auto-shorts/${path.basename(file.path)}`;
  return res.status(200).json({
    success: true,
    localPath: file.path,
    url: relUrl,
    filename: file.originalname,
    size: file.size,
  });
}
import { Request, Response } from "express";
import { AICompanyConfigService, aiProviderService } from "@workspace/ai";
import { YtDlpService, AutoClipperService, ProductionRenderQueue, type LlmHighlightRankerFn } from "@workspace/video-engine-runtime";
import { NotificationService } from "../../../services/notifications/notification.service";
import { assertRequestPlanFeature, serializePlanError } from "../../../middleware/plan-feature-guard";
import { PlanFeatureLockedError } from "@workspace/social-media";
import path from "path";
import fs from "fs";

function buildOptionalClipRanker(companyId?: string): LlmHighlightRankerFn | undefined {
  return async (prompt: string): Promise<string> => {
    const { settings } = await AICompanyConfigService.getCompanyAISettings(companyId, { purpose: "general" });
    const res = await aiProviderService.generateWithFailover(
      settings,
      prompt,
      {
        system: "Return ONLY valid JSON matching the requested clips schema. No markdown or commentary.",
        max_tokens: 1400,
        temperature: 0.2,
        timeoutMs: 20_000,
      },
      {
        purpose: "general",
        providerOrder: ["gemini", "openai", "groq", "claude"],
      }
    );
    return res.text;
  };
}

export function sanitizeMediaError(rawError: any): string {
  if (!rawError) return "An unexpected error occurred while processing the video.";
  const fullText = [
    typeof rawError === "string" ? rawError : "",
    rawError?.message || "",
    rawError?.stderr || "",
    rawError?.stdout || "",
  ].filter(Boolean).join(" ");

  if (
    fullText.includes("Sign in to confirm you're not a bot") ||
    fullText.includes("Sign in to confirm you’re not a bot") ||
    fullText.toLowerCase().includes("not a bot")
  ) {
    return "YouTube has restricted automated access for this link on cloud servers. Please upload the video directly from your device using the Upload Video button.";
  }
  if (fullText.includes("Video unavailable") || fullText.includes("Private video")) {
    return "This video is unavailable, private, or has been removed.";
  }
  if (fullText.includes("ffmpeg is not installed")) {
    return "Media processing engine is initializing audio codecs. Please retry in a moment.";
  }
  if (fullText.includes("Invalid URL") || fullText.includes("not in the supported video platform allowlist")) {
    return "Please enter a valid YouTube, Instagram, TikTok, or Vimeo link.";
  }

  let msg = typeof rawError === "string" ? rawError : rawError?.message || String(rawError);
  msg = msg.replace(/(?:\/[a-zA-Z0-9_\-\.]+)+/g, "");
  msg = msg.replace(/(?:[a-zA-Z]:\\[a-zA-Z0-9_\-\.\\]+)/g, "");
  msg = msg.replace(/Command failed with exit code \d+:?/i, "").trim();
  msg = msg.replace(/Deprecated Feature:[^.]+\./i, "").trim();
  msg = msg.replace(/^ERROR:\s*/i, "").trim();

  if (!msg || msg.length < 5) {
    return "Failed to process video. Please verify the URL or upload the video directly.";
  }

  return msg.length > 250 ? msg.slice(0, 250) + "..." : msg;
}

export async function ingestMetadataHandler(req: Request, res: Response) {
  try {
    const url = typeof req.query.url === "string" ? req.query.url.trim() : "";
    if (!url) {
      return res.status(400).json({ success: false, error: "URL_REQUIRED", message: "Video URL is required." });
    }

    const val = YtDlpService.validateUrl(url);
    if (!val.valid) {
      return res.status(400).json({ success: false, error: "INVALID_URL", message: val.error });
    }

    const metadata = await YtDlpService.fetchMetadata(val.normalizedUrl!);
    return res.status(200).json({ success: true, metadata });
  } catch (err: any) {
    console.error("[MediaIngest Error]:", err?.message || err);
    return res.status(502).json({
      success: false,
      error: "METADATA_FETCH_FAILED",
      message: sanitizeMediaError(err),
    });
  }
}

export async function ingestDownloadHandler(req: Request, res: Response) {
  try {
    const { url, extractAudio = false, timeRange } = req.body || {};
    const { localPath } = req.body || {};
    let targetSource = "";
    if (localPath && typeof localPath === "string" && fs.existsSync(localPath)) {
      targetSource = localPath;
    } else if (url && typeof url === "string" && url.trim().length > 0) {
      const val = YtDlpService.validateUrl(url);
      if (!val.valid) {
        return res.status(400).json({ success: false, error: "INVALID_URL", message: val.error });
      }
      targetSource = val.normalizedUrl!;
    } else {
      return res.status(400).json({ success: false, error: "SOURCE_REQUIRED", message: "Either a valid video URL or uploaded video path is required." });
    }

    const uploadsDir = path.resolve(process.cwd(), "uploads", "ingest");
    if (!fs.existsSync(uploadsDir)) fs.mkdirSync(uploadsDir, { recursive: true });

    if (extractAudio) {
      const result = await YtDlpService.extractAudio(targetSource, {
        outputDir: uploadsDir,
        timeRange,
      });

      const relPath = `/uploads/ingest/${path.basename(result.audioPath)}`;
      return res.status(200).json({
        success: true,
        type: "audio",
        url: relPath,
        localPath: result.audioPath,
        metadata: result.metadata,
      });
    }

    const result = await YtDlpService.downloadVideo(targetSource, {
      outputDir: uploadsDir,
      timeRange,
    });

    const relPath = `/uploads/ingest/${path.basename(result.outputPath)}`;
    return res.status(200).json({
      success: true,
      type: "video",
      url: relPath,
      localPath: result.outputPath,
      metadata: result.metadata,
    });
  } catch (err: any) {
    console.error("[MediaIngest Download Error]:", err?.message || err);
    return res.status(502).json({
      success: false,
      error: "DOWNLOAD_FAILED",
      message: sanitizeMediaError(err),
    });
  }
}

export async function ingestAutoClipHandler(req: Request, res: Response) {
  try {
    await assertRequestPlanFeature(req, "auto_clipper");
  } catch (err: any) {
    if (err instanceof PlanFeatureLockedError || err?.code === "PLAN_FEATURE_LOCKED") {
      return res.status(403).json(serializePlanError(err));
    }
    return res.status(500).json({ success: false, error: "PLAN_CHECK_FAILED", message: err?.message || "Plan check failed." });
  }
  if (process.env.ENABLE_AUTO_CLIPPER !== "true") {
    return res.status(503).json({
      success: false,
      error: "FEATURE_COMING_SOON",
      message: "Auto Clipper is coming soon and is currently disabled.",
    });
  }
  try {
    const {
      url,
      localPath,
      projectId,
      maxShorts = 3,
      targetShortDurationSec = 35,
      aspectRatio = "9:16",
      subtitleStyle: rawSubtitleStyle = "bold-yellow",
      backgroundMusic = "upbeat",
      includeMotionGraphics = true,
      language = "en",
      sync = false,
    } = req.body || {};
    // The app sends neutral style names; the clipper runtime still uses its older keys.
    const subtitleStyle = (({ "bold-yellow": "hormozi-yellow", "clean-modern": "vox-clean" } as Record<string, string>)[rawSubtitleStyle] ?? rawSubtitleStyle) as any;

    const allowedUploadsRoot = path.resolve(process.cwd(), "uploads");
    let targetSource = "";
    if (localPath && typeof localPath === "string") {
      const resolvedLocal = path.resolve(localPath);
      if (!resolvedLocal.startsWith(allowedUploadsRoot + path.sep) || !fs.existsSync(resolvedLocal)) {
        return res.status(400).json({ success: false, error: "INVALID_LOCAL_PATH", message: "Uploaded file path is invalid or not found." });
      }
      targetSource = resolvedLocal;
    } else if (url && typeof url === "string" && url.trim().length > 0) {
      const val = YtDlpService.validateUrl(url);
      if (!val.valid) {
        return res.status(400).json({ success: false, error: "INVALID_URL", message: val.error });
      }
      targetSource = val.normalizedUrl!;
    } else {
      return res.status(400).json({ success: false, error: "SOURCE_REQUIRED", message: "Either a valid video URL or uploaded video path is required." });
    }

    const baseUrl = `${req.protocol}://${req.get("host") || "localhost:4007"}`;
    const queue = ProductionRenderQueue.getInstance();
    const callerUser = (req as any).user;
    const llmRanker = buildOptionalClipRanker(callerUser?.id ? String(callerUser.id) : undefined);

    if (sync) {
      // Direct execution
      const result = await AutoClipperService.autoClip(targetSource, {
        maxShorts,
        targetShortDurationSec,
        aspectRatio,
        subtitleStyle,
        backgroundMusic,
        includeMotionGraphics,
        language,
        baseUrl,
        llmRanker,
      });
      return res.status(200).json({ success: true, result });
    }

    // High-concurrency zero-latency job dispatch
    const ticket = queue.enqueue(
      "auto-clip",
      async (updateProgress) => {
        updateProgress(10);
        try {
          const result = await AutoClipperService.autoClip(targetSource, {
            maxShorts,
            targetShortDurationSec,
            aspectRatio,
            subtitleStyle,
            backgroundMusic,
            includeMotionGraphics,
            language,
            baseUrl,
            llmRanker,
          });
          updateProgress(100);
          if (callerUser?.id) {
            const count = Array.isArray((result as any)?.shorts) ? (result as any).shorts.length : 0;
            const pid = typeof projectId === "string" && projectId.trim() ? projectId.trim() : null;
            void NotificationService.dispatch({
              userId: String(callerUser.id),
              projectId: pid,
              type: "library_import",
              title: "Auto Clipper Complete",
              message: count > 0 ? `${count} clip(s) ready in Library.` : "Your Auto Clipper job finished.",
              route: "/library",
              link: "/library",
              data: { kind: "auto_clipper" },
            }).catch(() => {});
          }
          return result;
        } catch (jobErr: any) {
          if (callerUser?.id) {
            const pid = typeof projectId === "string" && projectId.trim() ? projectId.trim() : null;
            void NotificationService.dispatch({
              userId: String(callerUser.id),
              projectId: pid,
              type: "library_import",
              title: "Auto Clipper Failed",
              message: sanitizeMediaError(jobErr),
              route: "/library",
              link: "/library",
              data: { kind: "auto_clipper_error" },
            }).catch(() => {});
          }
          throw jobErr;
        }
      },
      { data: { url: targetSource, maxShorts, aspectRatio, subtitleStyle, backgroundMusic } }
    );

    return res.status(202).json({
      success: true,
      ticket,
      message: "Auto-clip job queued successfully with zero latency.",
    });
  } catch (err: any) {
    console.error("[MediaIngest AutoClip Error]:", err?.message || err);
    if (err?.code === "MEDIA_TOO_LONG" || err?.statusCode === 400) {
      return res.status(400).json({
        success: false,
        error: err?.code || "MEDIA_TOO_LONG",
        message: err?.message || "Auto-Clipper supports videos up to 10 minutes (600 seconds).",
      });
    }
    return res.status(502).json({
      success: false,
      error: "AUTOCLIP_FAILED",
      message: sanitizeMediaError(err),
    });
  }
}

export function queueJobStatusHandler(req: Request, res: Response) {
  const jobId = req.params.jobId;
  const queue = ProductionRenderQueue.getInstance();
  const job = queue.getJob(jobId);

  if (!job) {
    return res.status(404).json({ success: false, error: "JOB_NOT_FOUND", message: `Job ${jobId} not found.` });
  }

  return res.status(200).json({
    success: true,
    job: {
      id: job.id,
      type: job.type,
      status: job.status,
      progress: job.progress,
      result: job.result,
      error: job.error ? sanitizeMediaError(job.error) : undefined,
      createdAt: job.createdAt,
      startedAt: job.startedAt,
      completedAt: job.completedAt,
    },
  });
}
