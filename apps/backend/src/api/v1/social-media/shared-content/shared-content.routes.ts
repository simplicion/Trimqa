import crypto from "crypto";
import fs from "fs";
import os from "os";
import path from "path";
import { Router, Request, Response } from "express";
import multer from "multer";
import { prisma } from "@workspace/db";
import { assertSafeMediaUrl, findFlagshipTemplate, SocialPostService } from "@workspace/social-media";
import { redis } from "../../../../config/redis";
import { WorkerAutoscalerService } from "../../../../services/infra/worker-autoscaler.service";
import { decrementCycleCounterOnFailure, getRequestEntitlements, incrementCycleCounter, serializePlanError } from "../../../../middleware/plan-feature-guard";
import { choreograph2DBlueprint, designCarouselFromPrompt, getProjectContentLanguages } from "@workspace/ai";
import {
  BridgeVisionInjectionSchema,
  CarouselDesignRequestSchema,
  CarouselSlideSpecSchema,
  RepurposeRequestSchema,
  SharedContentIngestSchema,
  type ProjectContentLanguages,
} from "@workspace/video-contracts";
import { z } from "zod";
import { userOfRequest, sendRouteError } from "../route-errors";
import { extractSharedContent, type UploadedSharedFile } from "../../../../services/shared-content/extractor.service";
import { analyzeSharedPost } from "../../../../services/shared-content/post-analyst.service";
import { repurposeSharedContent } from "../../../../services/shared-content/repurpose.service";
import { reapExpiredBridgeDirs, resolveVisionMode } from "../../../../services/shared-content/visual-analyzer.service";
import { NotificationService } from "../../../../services/notifications/notification.service";
import { deleteObjectFromR2, isR2Configured, uploadBufferToR2 } from "../../../../services/storage/r2-storage";

const router = Router();

// Hourly orphan reaper for abandoned bridge keyframe directories (>24h old).
const reaperTimer = setInterval(() => {
  try {
    reapExpiredBridgeDirs();
  } catch {}
}, 60 * 60 * 1000);
if (typeof reaperTimer.unref === "function") reaperTimer.unref();

function isBridgeAuthorized(req: Request): boolean {
  if (resolveVisionMode() !== "bridge") return false;
  const secret = (process.env.BRIDGE_ADMIN_SECRET || "").trim();
  if (process.env.NODE_ENV === "production" && !secret) return false;
  if (!secret) return true;
  const got = String(req.headers["x-bridge-secret"] || "");
  const a = Buffer.from(got);
  const b = Buffer.from(secret);
  return a.length === b.length && crypto.timingSafeEqual(a, b);
}

const ALLOWED_SHARED_MIME = /^(image\/(jpeg|jpg|png|webp|gif|heic|heif)|video\/(mp4|quicktime|webm|3gpp|x-matroska|mpeg)|application\/pdf)$/i;

const sharedUpload = multer({
  storage: multer.diskStorage({
    destination: (_req, _file, cb) => {
      const dir = path.join(os.tmpdir(), "trimqa-shared-uploads");
      fs.mkdirSync(dir, { recursive: true });
      cb(null, dir);
    },
    filename: (_req, file, cb) => {
      const safeExt = path.extname(file.originalname || "").replace(/[^a-zA-Z0-9.]/g, "").slice(0, 10) || ".bin";
      cb(null, `sh_${Date.now()}_${crypto.randomUUID().slice(0, 8)}${safeExt}`);
    },
  }),
  fileFilter: (_req, file, cb) => {
    if (ALLOWED_SHARED_MIME.test(file.mimetype || "")) {
      cb(null, true);
    } else {
      const err: any = new Error(`Unsupported shared file type: ${file.mimetype}`);
      err.code = "UNSUPPORTED_FILE_TYPE";
      err.statusCode = 400;
      cb(err);
    }
  },
  limits: { fileSize: 250 * 1024 * 1024, files: 12 },
});

const db = () => prisma as any;

function requestedProjectId(req: Request): string {
  const fromQuery = typeof req.query?.projectId === "string" ? req.query.projectId.trim() : "";
  if (fromQuery) return fromQuery;
  const fromBody = typeof req.body?.projectId === "string" ? req.body.projectId.trim() : "";
  return fromBody;
}

async function assertProjectOwned(userId: string, projectId: string): Promise<boolean> {
  if (!projectId) return false;
  if (typeof db().project?.findFirst !== "function") return true;
  const p = await db().project.findFirst({ where: { id: projectId, userId }, select: { id: true } });
  return Boolean(p);
}

async function loadBrandContext(
  userId: string,
  projectId: string
): Promise<{
  text: string;
  brandName?: string;
  contentLanguages: ProjectContentLanguages;
}> {
  try {
    const profile = await db().brandVoiceProfile.findFirst({
      where: { userId, projectId },
      orderBy: { updatedAt: "desc" },
    });
    const project = await db().project?.findFirst?.({
      where: { id: projectId, userId },
      select: { name: true },
    });
    const contentLanguages = getProjectContentLanguages(profile);
    if (!profile) return { text: "", brandName: project?.name || undefined, contentLanguages };
    const metaBrand = profile.metadata?.brand && typeof profile.metadata.brand === "object" ? profile.metadata.brand : {};
    const lines = [
      metaBrand.brandName || profile.brandName || project?.name
        ? `Brand: ${metaBrand.brandName || profile.brandName || project?.name}`
        : "",
      metaBrand.industry || profile.industry ? `Industry: ${metaBrand.industry || profile.industry}` : "",
      metaBrand.positioning || profile.brandPositioning
        ? `Positioning: ${metaBrand.positioning || profile.brandPositioning}`
        : "",
      profile.tone ? `Tone: ${profile.tone}` : "",
      profile.targetAudience ? `Audience: ${profile.targetAudience}` : "",
      Array.isArray(profile.forbiddenWords) && profile.forbiddenWords.length
        ? `Avoid words: ${profile.forbiddenWords.join(", ")}`
        : "",
    ].filter(Boolean);
    return {
      text: lines.join("\n"),
      brandName: metaBrand.brandName || profile.brandName || project?.name || undefined,
      contentLanguages,
    };
  } catch {
    return { text: "", contentLanguages: getProjectContentLanguages(null) };
  }
}

async function processSharedItemAsync(params: {
  itemId: string;
  userId: string;
  projectId: string;
  rawUrl?: string;
  rawSharedText?: string;
  sourceHint?: any;
  formatHint?: any;
  uploadedFiles: UploadedSharedFile[];
}) {
  try {
    await db().sharedContentItem.update({
      where: { id: params.itemId },
      data: { status: "extracting", stage: "extracting_media", progress: 25 },
    });

    const extracted = await extractSharedContent({
      userId: params.userId,
      itemId: params.itemId,
      rawUrl: params.rawUrl,
      rawSharedText: params.rawSharedText,
      sourceHint: params.sourceHint,
      formatHint: params.formatHint,
      uploadedFiles: params.uploadedFiles,
    });

    if (extracted.visual.awaitingBridge) {
      await db().sharedContentItem.update({
        where: { id: params.itemId },
        data: {
          sourcePlatform: extracted.sourcePlatform,
          sourceFormat: extracted.sourceFormat,
          sourceUrl: extracted.sourceUrl,
          canonicalUrl: extracted.canonicalUrl,
          rawSharedText: extracted.rawSharedText,
          authorHandle: extracted.authorHandle,
          title: extracted.title,
          thumbnailUrl: extracted.thumbnailUrl,
          durationSec: extracted.durationSec,
          transcript: extracted.transcript,
          slideTextsJson: extracted.slideTexts,
          extractedFrameCount: extracted.visual.frameCount,
          bridgeDir: extracted.visual.bridgeDir ?? null,
          visionModeUsed: "bridge",
          status: "awaiting_vision_bridge",
          stage: "awaiting_vision_bridge",
          progress: 65,
        },
      });
      return;
    }

    await db().sharedContentItem.update({
      where: { id: params.itemId },
      data: { status: "analyzing", stage: "analyzing_structure", progress: 70 },
    });

    const brand = await loadBrandContext(params.userId, params.projectId);
    const analysis = await analyzeSharedPost({
      userId: params.userId,
      platform: extracted.sourcePlatform,
      format: extracted.sourceFormat,
      title: extracted.title,
      authorHandle: extracted.authorHandle,
      transcript: extracted.transcript,
      slideTexts: extracted.slideTexts,
      shotLog: extracted.visual.shotLog,
      brandContext: brand.text,
    });

    let intelligenceId: string | null = null;
    if (extracted.sourceFormat === "reel" || extracted.sourceFormat === "video") {
      try {
        const intel = await db().postVideoIntelligence.create({
          data: {
            userId: params.userId,
            projectId: params.projectId,
            assetUrl: extracted.canonicalUrl || extracted.sourceUrl || null,
            durationSec: extracted.durationSec ?? null,
            hookScore: analysis.hookScore ?? 0,
            visualHookAnalysis: analysis.visualStyle || null,
            audioHookTranscript: analysis.hook || null,
            pacingScore: analysis.hasVisualAnalysis ? 78 : 65,
            energyLevel: extracted.visual.shotLog?.shots?.[0]?.energy || "medium",
            detectedFormat: extracted.sourceFormat,
            speechTranscript: extracted.transcript || null,
            viralityHypothesis: (analysis.whyItWorks || []).join(" · ") || null,
          },
        });
        intelligenceId = intel?.id ?? null;
      } catch {
        // Optional enrichment link; never fail ingestion if table write skips
      }
    }

    const updatedItem = await db().sharedContentItem.update({
      where: { id: params.itemId },
      data: {
        sourcePlatform: extracted.sourcePlatform,
        sourceFormat: extracted.sourceFormat,
        sourceUrl: extracted.sourceUrl,
        canonicalUrl: extracted.canonicalUrl,
        rawSharedText: extracted.rawSharedText,
        authorHandle: extracted.authorHandle,
        title: extracted.title,
        thumbnailUrl: extracted.thumbnailUrl,
        durationSec: extracted.durationSec,
        transcript: extracted.transcript,
        slideTextsJson: extracted.slideTexts,
        extractedFrameCount: extracted.visual.frameCount,
        shotLogJson: extracted.visual.shotLog ?? null,
        analysisJson: analysis,
        intelligenceId,
        visionModeUsed: extracted.visual.modeUsed,
        status: "ready",
        stage: "done",
        progress: 100,
        errorMessage: null,
      },
    });
    if (updatedItem?.userId) {
      const route = `/projects/${params.projectId}/shared_content`;
      void NotificationService.dispatch({
        userId: String(updatedItem.userId),
        projectId: params.projectId,
        type: "shared_content_ready",
        title: "Shared Content Ready",
        message: `"${(extracted.title || "Post").slice(0, 70)}" is analyzed and ready to repurpose.`,
        route,
        link: route,
        dedupeKey: `shared_ready:${params.itemId}`,
        data: { kind: "shared_content_ready", itemId: params.itemId },
      }).catch(() => {});
    }
  } catch (err: any) {
    console.error("[shared-content] processing failed:", err?.message || err);
    const failedItem = await db().sharedContentItem
      .update({
        where: { id: params.itemId },
        data: {
          status: "failed",
          stage: "failed",
          errorMessage: String(err?.message || "Failed to process shared content").slice(0, 400),
        },
      })
      .catch(() => null);
    if (failedItem?.userId) {
      const route = `/projects/${params.projectId}/shared_content`;
      void NotificationService.dispatch({
        userId: String(failedItem.userId),
        projectId: params.projectId,
        type: "shared_content_error",
        title: "Shared Content Failed",
        message: String(err?.message || "Could not analyze shared post.").slice(0, 120),
        route,
        link: route,
        dedupeKey: `shared_err:${params.itemId}`,
        data: { kind: "shared_content_error", itemId: params.itemId },
      }).catch(() => {});
    }
  } finally {
    for (const f of params.uploadedFiles) {
      try {
        fs.rmSync(f.path, { force: true });
      } catch {}
    }
  }
}

function summarizeOutputs(outputs: any[]): Record<string, any> {
  const map: Record<string, any> = {};
  for (const o of outputs || []) {
    if (!map[o.outputType] || new Date(o.updatedAt) > new Date(map[o.outputType].updatedAt)) {
      map[o.outputType] = {
        id: o.id,
        outputType: o.outputType,
        status: o.status,
        title: o.title,
        linkedPostId: o.linkedPostId,
        updatedAt: o.updatedAt,
      };
    }
  }
  return map;
}

// POST /api/v1/social-media/shared-content/ingest
router.post("/ingest", (req: Request, res: Response, next) => {
  sharedUpload.array("files", 12)(req, res, (err: any) => {
    if (err) {
      return res.status(err.statusCode === 400 ? 400 : 400).json({
        success: false,
        code: err.code || "UPLOAD_REJECTED",
        error: String(err.message || "Invalid uploaded file."),
      });
    }
    next();
  });
}, async (req: Request, res: Response) => {
  try {
    const userId = userOfRequest(req);
    if (!userId) return res.status(401).json({ success: false, code: "UNAUTHORIZED", error: "Authentication required" });

    const parsed = SharedContentIngestSchema.safeParse({
      projectId: req.body?.projectId,
      url: req.body?.url || undefined,
      sharedText: req.body?.sharedText || undefined,
      sourceHint: req.body?.sourceHint || undefined,
      formatHint: req.body?.formatHint || undefined,
    });
    if (!parsed.success) {
      return res.status(400).json({ success: false, code: "INVALID_INPUT", error: "Provide a valid projectId and URL, text, or media file(s)." });
    }

    // Strict IDOR check: verify projectId belongs to caller's userId.
    const project = await db().project?.findFirst?.({
      where: { id: parsed.data.projectId, userId },
      select: { id: true },
    });
    if (!project) {
      return res.status(404).json({ success: false, code: "PROJECT_NOT_FOUND", error: "Project not found" });
    }

    const uploadedFiles: UploadedSharedFile[] = Array.isArray(req.files)
      ? (req.files as Express.Multer.File[]).map((f) => ({
          path: f.path,
          originalname: f.originalname,
          mimetype: f.mimetype,
          size: f.size,
        }))
      : [];

    if (!parsed.data.url && !parsed.data.sharedText && uploadedFiles.length === 0) {
      return res.status(400).json({ success: false, code: "EMPTY_SHARE", error: "Share a URL, post text, image, video, or PDF carousel." });
    }

    const item = await db().sharedContentItem.create({
      data: {
        projectId: parsed.data.projectId,
        userId,
        sourcePlatform: parsed.data.sourceHint ?? "unknown",
        sourceFormat: parsed.data.formatHint ?? "unknown",
        sourceUrl: parsed.data.url ?? null,
        rawSharedText: parsed.data.sharedText ?? null,
        status: "queued",
        stage: "queued",
        progress: 5,
      },
    });

    // Fire-and-forget async extraction (client polls or receives refresh).
    void processSharedItemAsync({
      itemId: item.id,
      userId,
      projectId: parsed.data.projectId,
      rawUrl: parsed.data.url,
      rawSharedText: parsed.data.sharedText,
      sourceHint: parsed.data.sourceHint,
      formatHint: parsed.data.formatHint,
      uploadedFiles,
    });

    return res.status(202).json({ success: true, item });
  } catch (err) {
    return sendRouteError(res, err, "shared-content:ingest");
  }
});

// GET /api/v1/social-media/shared-content?projectId=...&status=...&platform=...
router.get("/", async (req: Request, res: Response) => {
  try {
    const userId = userOfRequest(req);
    if (!userId) return res.status(401).json({ success: false, code: "UNAUTHORIZED", error: "Authentication required" });

    const projectId = requestedProjectId(req);
    if (!projectId) {
      return res.status(400).json({ success: false, code: "PROJECT_REQUIRED", error: "projectId is required for strict project isolation." });
    }
    if (!(await assertProjectOwned(userId, projectId))) {
      return res.status(404).json({ success: false, code: "PROJECT_NOT_FOUND", error: "Project not found" });
    }

    const where: any = { userId, projectId };
    if (typeof req.query.status === "string" && req.query.status.trim() && req.query.status !== "all") {
      where.status = req.query.status.trim();
    }
    if (typeof req.query.platform === "string" && req.query.platform.trim() && req.query.platform !== "all") {
      where.sourcePlatform = req.query.platform.trim();
    }

    const rows = await db().sharedContentItem.findMany({
      where,
      orderBy: { createdAt: "desc" },
      take: 80,
      include: { outputs: { orderBy: { updatedAt: "desc" } } },
    });

    const items = rows.map((r: any) => ({
      ...r,
      bridgeDir: undefined, // never leak internal filesystem path
      outputsByType: summarizeOutputs(r.outputs),
    }));
    return res.json({ success: true, items });
  } catch (err) {
    return sendRouteError(res, err, "shared-content:list");
  }
});

// GET /api/v1/social-media/shared-content/:id
router.get("/:id", async (req: Request, res: Response) => {
  try {
    const userId = userOfRequest(req);
    if (!userId) return res.status(401).json({ success: false, code: "UNAUTHORIZED", error: "Authentication required" });

    const scopeProjectId = requestedProjectId(req);
    const row = await db().sharedContentItem.findFirst({
      where: { id: String(req.params.id), userId, ...(scopeProjectId ? { projectId: scopeProjectId } : {}) },
      include: { outputs: { orderBy: { updatedAt: "desc" } } },
    });
    if (!row) return res.status(404).json({ success: false, code: "NOT_FOUND", error: "Shared content item not found" });

    return res.json({
      success: true,
      item: { ...row, bridgeDir: undefined, outputsByType: summarizeOutputs(row.outputs) },
    });
  } catch (err) {
    return sendRouteError(res, err, "shared-content:get");
  }
});

// POST /api/v1/social-media/shared-content/:id/repurpose
router.post("/:id/repurpose", async (req: Request, res: Response) => {
  try {
    const userId = userOfRequest(req);
    if (!userId) return res.status(401).json({ success: false, code: "UNAUTHORIZED", error: "Authentication required" });

    const parsed = RepurposeRequestSchema.safeParse(req.body || {});
    if (!parsed.success) {
      return res.status(400).json({ success: false, code: "INVALID_REQUEST", error: "Invalid repurpose options." });
    }

    const scopeProjectId = requestedProjectId(req);
    const item = await db().sharedContentItem.findFirst({
      where: { id: String(req.params.id), userId, ...(scopeProjectId ? { projectId: scopeProjectId } : {}) },
    });
    if (!item) return res.status(404).json({ success: false, code: "NOT_FOUND", error: "Shared content item not found" });

    const brand = await loadBrandContext(userId, item.projectId);
    const formatKey =
      parsed.data.targetFormat === "carousel"
        ? "carousel"
        : parsed.data.targetFormat === "text_post"
        ? "textPost"
        : "video";
    const result = await repurposeSharedContent({
      userId,
      sourcePlatform: item.sourcePlatform,
      sourceFormat: item.sourceFormat,
      sourceTitle: item.title || "Shared Content",
      transcript: item.transcript || "",
      slideTexts: Array.isArray(item.slideTextsJson) ? item.slideTextsJson : [],
      analysis: item.analysisJson || null,
      request: parsed.data,
      brandContext: brand.text,
      creatorName: brand.brandName,
      language: parsed.data.language ?? brand.contentLanguages[formatKey],
    });

    const output = await db().sharedContentOutput.create({
      data: {
        sharedItemId: item.id,
        userId,
        outputType: parsed.data.targetFormat,
        title: result.title,
        status: "ready",
        payloadJson: result.payload,
      },
    });

    return res.status(201).json({ success: true, output });
  } catch (err) {
    return sendRouteError(res, err, "shared-content:repurpose");
  }
});

// POST /api/v1/social-media/shared-content/:id/outputs/:outputId/choreograph-2d
router.post("/:id/outputs/:outputId/choreograph-2d", async (req: Request, res: Response) => {
  try {
    const userId = userOfRequest(req);
    if (!userId) return res.status(401).json({ success: false, code: "UNAUTHORIZED", error: "Authentication required" });

    const scopeProjectId = requestedProjectId(req);
    const item = await db().sharedContentItem.findFirst({
      where: { id: String(req.params.id), userId, ...(scopeProjectId ? { projectId: scopeProjectId } : {}) },
    });
    if (!item) return res.status(404).json({ success: false, code: "NOT_FOUND", error: "Shared content item not found" });

    const scriptOut = await db().sharedContentOutput.findFirst({
      where: { id: String(req.params.outputId), sharedItemId: item.id, userId },
    });
    if (!scriptOut) return res.status(404).json({ success: false, code: "NOT_FOUND", error: "Script output not found" });

    const payload = scriptOut.payloadJson || {};
    const lines: string[] = Array.isArray(payload.lines) && payload.lines.length
      ? payload.lines.map(String)
      : String(payload.script || "").split(/\n+/).map((l) => l.trim()).filter(Boolean);
    if (!lines.length) {
      return res.status(400).json({ success: false, code: "EMPTY_SCRIPT", error: "Script has no spoken lines to animate." });
    }

    const brand = await loadBrandContext(userId, item.projectId);
    const blueprint = await choreograph2DBlueprint({
      companyId: userId,
      title: String(req.body?.title || scriptOut.title || item.title || "AI Video"),
      scriptLines: lines,
      brandContext: brand.text,
      templateId: typeof req.body?.templateId === "string" ? req.body.templateId : undefined,
      aspectRatio: ["9:16", "16:9", "1:1"].includes(req.body?.aspectRatio) ? req.body.aspectRatio : "9:16",
      sourceVisualStyle: item.analysisJson?.visualStyle,
      instructions: typeof req.body?.instructions === "string" ? req.body.instructions : undefined,
      language: brand.contentLanguages.video,
    });

    const bpOutput = await db().sharedContentOutput.create({
      data: {
        sharedItemId: item.id,
        userId,
        outputType: "blueprint_2d",
        title: `${blueprint.title} (2D Plan)`,
        status: "ready",
        payloadJson: blueprint,
      },
    });

    return res.status(201).json({ success: true, output: bpOutput, blueprint });
  } catch (err) {
    return sendRouteError(res, err, "shared-content:choreograph-2d");
  }
});

// POST /api/v1/social-media/shared-content/:id/outputs/:outputId/create-post
router.post("/:id/outputs/:outputId/create-post", async (req: Request, res: Response) => {
  try {
    const userId = userOfRequest(req);
    if (!userId) return res.status(401).json({ success: false, code: "UNAUTHORIZED", error: "Authentication required" });

    const scopeProjectId = requestedProjectId(req);
    const item = await db().sharedContentItem.findFirst({
      where: { id: String(req.params.id), userId, ...(scopeProjectId ? { projectId: scopeProjectId } : {}) },
    });
    const out = await db().sharedContentOutput.findFirst({
      where: { id: String(req.params.outputId), sharedItemId: String(req.params.id), userId },
    });
    if (!item || !out) return res.status(404).json({ success: false, code: "NOT_FOUND", error: "Output not found" });

    const p = out.payloadJson || {};
    const bodyMediaUrls: string[] = Array.isArray(req.body?.mediaUrls)
      ? req.body.mediaUrls.map((u: any) => String(u || "").trim()).filter(Boolean)
      : [];
    for (const u of bodyMediaUrls) {
      try {
        await assertSafeMediaUrl("carousel", u);
      } catch {
        return res.status(400).json({ success: false, code: "INVALID_MEDIA_URL", error: "Media URLs must be valid public HTTPS URLs." });
      }
    }
    const renderedMediaUrls: string[] = bodyMediaUrls.length
      ? bodyMediaUrls
      : Array.isArray(p.renderedSlides)
      ? p.renderedSlides.map((s: any) => String(s?.url || "").trim()).filter(Boolean)
      : [];
    const carouselPdfUrl =
      typeof req.body?.carouselPdfUrl === "string" && req.body.carouselPdfUrl.trim()
        ? req.body.carouselPdfUrl.trim()
        : typeof p.carouselPdfUrl === "string"
        ? p.carouselPdfUrl
        : null;
    if (carouselPdfUrl) {
      try {
        await assertSafeMediaUrl("carousel", carouselPdfUrl);
      } catch {
        return res.status(400).json({ success: false, code: "INVALID_MEDIA_URL", error: "PDF URL must be a valid public HTTPS URL." });
      }
    }
    const carouselSessionId =
      typeof req.body?.carouselSessionId === "string" && req.body.carouselSessionId.trim()
        ? req.body.carouselSessionId.trim()
        : typeof p.carouselSessionId === "string"
        ? p.carouselSessionId
        : null;
    const post = await SocialPostService.createPost(
      {
        projectId: item.projectId,
        title: out.title || item.title || "Repurposed Post",
        content: String(p.caption || p.script || out.title || ""),
        mediaType: out.outputType === "carousel" ? "carousel" : out.outputType === "video_2d" ? "video" : "document",
        mediaUrls: out.outputType === "carousel" ? renderedMediaUrls : undefined,
        thumbnailUrl: out.outputType === "carousel" ? renderedMediaUrls[0] || undefined : undefined,
        metadata: {
          hashtags: Array.isArray(p.hashtags) ? p.hashtags : [],
          sourceSharedItemId: item.id,
          sourceOutputId: out.id,
          ...(carouselPdfUrl ? { carouselPdfUrl } : {}),
          ...(carouselSessionId ? { carouselSessionId } : {}),
          ...(Array.isArray(req.body?.platforms) ? { platforms: req.body.platforms } : {}),
        },
      },
      userId
    );

    const updated = await db().sharedContentOutput.update({
      where: { id: out.id },
      data: { linkedPostId: post.id },
    });
    return res.status(201).json({ success: true, post, output: updated });
  } catch (err) {
    return sendRouteError(res, err, "shared-content:create-post");
  }
});

// POST /api/v1/social-media/shared-content/:id/retry (re-run extraction/analysis on failed item)
router.post("/:id/retry", async (req: Request, res: Response) => {
  try {
    const userId = userOfRequest(req);
    if (!userId) return res.status(401).json({ success: false, code: "UNAUTHORIZED", error: "Authentication required" });

    const scopeProjectId = requestedProjectId(req);
    const item = await db().sharedContentItem.findFirst({
      where: { id: String(req.params.id), userId, ...(scopeProjectId ? { projectId: scopeProjectId } : {}) },
    });
    if (!item) return res.status(404).json({ success: false, code: "NOT_FOUND", error: "Shared content item not found" });

    const reset = await db().sharedContentItem.update({
      where: { id: item.id },
      data: { status: "queued", stage: "queued", progress: 5, errorMessage: null },
    });
    void processSharedItemAsync({
      itemId: item.id,
      userId,
      projectId: item.projectId,
      rawUrl: item.sourceUrl || undefined,
      rawSharedText: item.rawSharedText || undefined,
      sourceHint: item.sourcePlatform || undefined,
      formatHint: item.sourceFormat || undefined,
      uploadedFiles: [],
    });
    return res.status(202).json({ success: true, item: reset });
  } catch (err) {
    return sendRouteError(res, err, "shared-content:retry");
  }
});

// POST /api/v1/social-media/shared-content/:id/outputs/:outputId/attach-video
router.post("/:id/outputs/:outputId/attach-video", async (req: Request, res: Response) => {
  try {
    const userId = userOfRequest(req);
    if (!userId) return res.status(401).json({ success: false, code: "UNAUTHORIZED", error: "Authentication required" });

    const scopeProjectId = requestedProjectId(req);
    const item = await db().sharedContentItem.findFirst({
      where: { id: String(req.params.id), userId, ...(scopeProjectId ? { projectId: scopeProjectId } : {}) },
    });
    if (!item) return res.status(404).json({ success: false, code: "NOT_FOUND", error: "Shared content item not found" });

    // Strict IDOR check: verify source outputId belongs to this item and user.
    const parentOut = await db().sharedContentOutput.findFirst({
      where: { id: String(req.params.outputId), sharedItemId: item.id, userId },
    });
    if (!parentOut) return res.status(404).json({ success: false, code: "NOT_FOUND", error: "Output not found" });

    const localVideoPath = typeof req.body?.localVideoPath === "string" ? req.body.localVideoPath : undefined;
    const videoUrl = typeof req.body?.videoUrl === "string" ? req.body.videoUrl : undefined;
    if (!localVideoPath && !videoUrl) {
      return res.status(400).json({ success: false, code: "VIDEO_REQUIRED", error: "Provide localVideoPath or videoUrl." });
    }

    const videoOut = await db().sharedContentOutput.create({
      data: {
        sharedItemId: item.id,
        userId,
        outputType: "video_2d",
        title: String(req.body?.title || `${item.title || "2D Video"}`),
        status: "ready",
        payloadJson: {
          blueprintOutputId: parentOut.id,
          localVideoPath,
          videoUrl,
          templateId: req.body?.templateId,
          durationMs: req.body?.durationMs,
        },
      },
    });
    return res.status(201).json({ success: true, output: videoOut });
  } catch (err) {
    return sendRouteError(res, err, "shared-content:attach-video");
  }
});

// POST /api/v1/social-media/shared-content/:id/outputs/:outputId/design-carousel
router.post("/:id/outputs/:outputId/design-carousel", async (req: Request, res: Response) => {
  try {
    const userId = userOfRequest(req);
    if (!userId) return res.status(401).json({ success: false, code: "UNAUTHORIZED", error: "Authentication required" });

    const scopeProjectId = requestedProjectId(req);
    const item = await db().sharedContentItem.findFirst({
      where: { id: String(req.params.id), userId, ...(scopeProjectId ? { projectId: scopeProjectId } : {}) },
    });
    if (!item) return res.status(404).json({ success: false, code: "NOT_FOUND", error: "Shared content item not found" });

    const existing = await db().sharedContentOutput.findFirst({
      where: { id: String(req.params.outputId), sharedItemId: item.id, userId },
    });
    if (!existing) return res.status(404).json({ success: false, code: "NOT_FOUND", error: "Carousel output not found" });

    const brand = await loadBrandContext(userId, item.projectId);
    const prevPayload = existing.payloadJson && typeof existing.payloadJson === "object" ? existing.payloadJson : {};
    const slides = Array.isArray(prevPayload.slides) ? prevPayload.slides : [];
    const useBrandIdentity = req.body?.useBrandIdentity !== false;
    const templateSelected = req.body?.templateSelected === true;
    const parsed = CarouselDesignRequestSchema.safeParse({
      prompt: typeof req.body?.prompt === "string" ? req.body.prompt : "",
      slides: slides.map((s: any, i: number) => ({
        index: Number(s?.index) || i + 1,
        role: String(s?.role || "value"),
        headline: String(s?.headline || ""),
        body: String(s?.body || ""),
      })),
      creatorName: typeof req.body?.creatorName === "string" ? req.body.creatorName : (useBrandIdentity ? brand.brandName : undefined),
      creatorHandle: typeof req.body?.creatorHandle === "string" ? req.body.creatorHandle : undefined,
      useBrandIdentity,
      templateSelected,
      rtl: Boolean(req.body?.rtl),
    });
    if (!parsed.success) {
      return res.status(400).json({ success: false, code: "INVALID_REQUEST", error: "Invalid carousel design prompt." });
    }

    const designSpec = await designCarouselFromPrompt({ companyId: userId, request: parsed.data });
    const updated = await db().sharedContentOutput.update({
      where: { id: existing.id },
      data: { payloadJson: { ...prevPayload, designSpec } },
    });
    return res.json({ success: true, designSpec, output: updated });
  } catch (err) {
    return sendRouteError(res, err, "shared-content:design-carousel");
  }
});

// POST /api/v1/social-media/shared-content/:id/outputs/:outputId/carousel-media
// Persists rendered 4:5 carousel slide images to Cloudflare R2 and automatically replaces any previous R2 slides.
router.post("/:id/outputs/:outputId/carousel-media", async (req: Request, res: Response) => {
  try {
    const userId = userOfRequest(req);
    if (!userId) return res.status(401).json({ success: false, code: "UNAUTHORIZED", error: "Authentication required" });

    const scopeProjectId = requestedProjectId(req);
    const item = await db().sharedContentItem.findFirst({
      where: { id: String(req.params.id), userId, ...(scopeProjectId ? { projectId: scopeProjectId } : {}) },
    });
    if (!item) return res.status(404).json({ success: false, code: "NOT_FOUND", error: "Shared content item not found" });

    const existing = await db().sharedContentOutput.findFirst({
      where: { id: String(req.params.outputId), sharedItemId: item.id, userId },
    });
    if (!existing) return res.status(404).json({ success: false, code: "NOT_FOUND", error: "Carousel output not found" });

    if (!isR2Configured()) {
      return res.status(503).json({
        success: false,
        code: "STORAGE_UNAVAILABLE",
        error: "Cloud storage is not configured on this server yet.",
      });
    }

    const slideUploadSchema = z.object({
      slides: z.array(
        z.object({
          index: z.number().int().min(1).max(20),
          imageBase64: z.string().min(64).max(8_000_000),
          mimeType: z.enum(["image/jpeg", "image/png"]).default("image/jpeg"),
        })
      ).min(1).max(12),
      designSpec: z.record(z.unknown()).optional(),
    });
    const parsed = slideUploadSchema.safeParse(req.body || {});
    if (!parsed.success) {
      return res.status(400).json({ success: false, code: "INVALID_SLIDES", error: "Provide 1 to 12 valid encoded carousel slides." });
    }

    const prevPayload = existing.payloadJson && typeof existing.payloadJson === "object" ? existing.payloadJson : {};
    const prevSlides: Array<{ key?: string }> = Array.isArray(prevPayload.renderedSlides) ? prevPayload.renderedSlides : [];

    const versionTs = Date.now().toString(36);
    const uploadedSlides: Array<{ index: number; key: string; url: string }> = [];
    for (const s of parsed.data.slides) {
      const ext = s.mimeType === "image/png" ? "png" : "jpg";
      const cleanB64 = s.imageBase64.replace(/^data:image\/[a-zA-Z+]+;base64,/, "");
      const buf = Buffer.from(cleanB64, "base64");
      if (buf.length < 256 || buf.length > 8 * 1024 * 1024) {
        return res.status(400).json({ success: false, code: "INVALID_IMAGE_SIZE", error: `Slide ${s.index} image size is invalid.` });
      }
      const key = `shared-carousels/${userId}/${item.id}/${existing.id}/${versionTs}_slide_${s.index}.${ext}`;
      const put = await uploadBufferToR2(buf, key, s.mimeType);
      uploadedSlides.push({ index: s.index, key: put.key, url: put.url });
    }

    // Delete old R2 slide objects after new slides are safely uploaded
    for (const oldSlide of prevSlides) {
      if (oldSlide?.key && typeof oldSlide.key === "string") {
        await deleteObjectFromR2(oldSlide.key).catch(() => {});
      }
    }

    const nextPayload = {
      ...prevPayload,
      ...(parsed.data.designSpec ? { designSpec: parsed.data.designSpec } : {}),
      renderedSlides: uploadedSlides,
    };
    const updated = await db().sharedContentOutput.update({
      where: { id: existing.id },
      data: { payloadJson: nextPayload },
    });
    return res.json({ success: true, renderedSlides: uploadedSlides, output: updated });
  } catch (err) {
    return sendRouteError(res, err, "shared-content:carousel-media");
  }
});

// POST /api/v1/social-media/shared-content/:id/outputs/:outputId/enqueue-carousel-v2
router.post("/:id/outputs/:outputId/enqueue-carousel-v2", async (req: Request, res: Response) => {
  try {
    const userId = userOfRequest(req);
    if (!userId) return res.status(401).json({ success: false, code: "UNAUTHORIZED", error: "Authentication required" });
    const scopeProjectId = requestedProjectId(req);
    const item = await db().sharedContentItem.findFirst({
      where: { id: String(req.params.id), userId, ...(scopeProjectId ? { projectId: scopeProjectId } : {}) },
    });
    if (!item) return res.status(404).json({ success: false, code: "NOT_FOUND", error: "Shared content item not found" });
    const existing = await db().sharedContentOutput.findFirst({
      where: { id: String(req.params.outputId), sharedItemId: item.id, userId },
    });
    if (!existing) return res.status(404).json({ success: false, code: "NOT_FOUND", error: "Carousel output not found" });

    const prevPayload = existing.payloadJson && typeof existing.payloadJson === "object" ? existing.payloadJson : {};
    const rawSlides = Array.isArray(prevPayload.slides) ? prevPayload.slides : [];
    const scriptText = rawSlides
      .map((s: any, i: number) => `Slide ${i + 1}: ${s?.headline || ""} — ${s?.body || ""}`.trim())
      .join("\n");
    const reqTplId = typeof req.body?.templateId === "string" && req.body.templateId.trim() ? req.body.templateId.trim() : null;
    const sysTpl = reqTplId ? findFlagshipTemplate(reqTplId) : null;
    let customTpl: any = null;
    if (reqTplId && !sysTpl) {
      customTpl = await db().carouselTemplate?.findFirst?.({
        where: { id: reqTplId, userId, projectId: item.projectId || "" },
      });
      if (!customTpl) {
        return res.status(404).json({ success: false, code: "TEMPLATE_NOT_FOUND", error: "Carousel template not found in this project." });
      }
    }

    const ent = await getRequestEntitlements(req, db()).catch(() => null);
    let incremented = false;
    if (ent && ent.maxCarouselsPerMonth != null) {
      try {
        await incrementCycleCounter(userId, ent.cycleKey, ent.planId, "carouselsCount", ent.maxCarouselsPerMonth, db());
        incremented = true;
      } catch (err: any) {
        if (err?.name === "PlanFeatureLockedError" || String(err?.code || "").startsWith("PLAN_")) {
          return res.status(403).json(serializePlanError(err));
        }
        throw err;
      }
    }

    const resolvedFormat = req.body?.format === "square" || req.body?.format === "portrait"
      ? req.body.format
      : (customTpl?.aspectRatio || sysTpl?.aspectRatio) === "1:1"
      ? "square"
      : "portrait";
    const resolvedTier = String(req.body?.renderTier || customTpl?.renderTier || sysTpl?.renderTier || "pro_visual").toLowerCase();
    let session: any;
    try {
      session = await db().carouselRenderSession.create({
        data: {
          userId,
          projectId: item.projectId || "",
          templateId: sysTpl ? sysTpl.id : reqTplId,
          renderTier: resolvedTier,
          kind: "render_carousel",
          mode: "script",
          status: "queued",
          progressPercent: 0,
          progressMessage: "Queued Shared Content Carousel Engine v2 render...",
          provider: typeof req.body?.provider === "string" ? req.body.provider : "ANTIGRAVITY",
          agentAccountId: typeof req.body?.agentAccountId === "string" ? req.body.agentAccountId : null,
          topicOrPrompt: String(req.body?.prompt || scriptText || existing.title || item.title || "Shared Carousel").slice(0, 6000),
          format: resolvedFormat,
          slideCount: Math.max(2, Math.min(12, Number(req.body?.slideCount || customTpl?.slideCountDefault || sysTpl?.slideCountDefault || rawSlides.length || 6))),
          useStockPhotos: req.body?.useStockPhotos !== undefined ? req.body.useStockPhotos !== false : (customTpl?.useStockPhotos ?? sysTpl?.useStockPhotos ?? true),
          useCutouts: req.body?.useCutouts !== undefined ? req.body.useCutouts !== false : (customTpl?.useCutouts ?? sysTpl?.supportsCutouts ?? true),
          usePanoramic: req.body?.usePanoramic !== undefined ? Boolean(req.body.usePanoramic) : Boolean(customTpl?.usePanoramic ?? sysTpl?.supportsPanoramic),
          useBrandIdentity: req.body?.useBrandIdentity !== undefined ? req.body.useBrandIdentity !== false : (customTpl?.useBrandIdentity ?? true),
          expiresAt: new Date(Date.now() + 24 * 3600 * 1000),
        },
      });
    } catch (err) {
      if (incremented && ent) {
        await decrementCycleCounterOnFailure(userId, ent.cycleKey, "carouselsCount", db());
      }
      throw err;
    }

    await db().sharedContentOutput.update({
      where: { id: existing.id },
      data: { payloadJson: { ...prevPayload, carouselSessionId: session.id } },
    });
    void WorkerAutoscalerService.wakeForRenderDemand("carousel_render").catch(() => {});
    if (redis && redis.status === "ready") {
      void redis.publish("carousel:job-queued", String(session.id)).catch(() => {});
    }
    return res.status(202).json({ success: true, session });
  } catch (err) {
    return sendRouteError(res, err, "shared-content:enqueue-carousel-v2");
  }
});

// PATCH /api/v1/social-media/shared-content/:id/outputs/:outputId (edit script/slides/title)
router.patch("/:id/outputs/:outputId", async (req: Request, res: Response) => {
  try {
    const userId = userOfRequest(req);
    if (!userId) return res.status(401).json({ success: false, code: "UNAUTHORIZED", error: "Authentication required" });
    const scopeProjectId = requestedProjectId(req);
    const parentItem = await db().sharedContentItem.findFirst({
      where: { id: String(req.params.id), userId, ...(scopeProjectId ? { projectId: scopeProjectId } : {}) },
      select: { id: true },
    });
    if (!parentItem) return res.status(404).json({ success: false, code: "NOT_FOUND", error: "Shared content item not found" });
    const existing = await db().sharedContentOutput.findFirst({
      where: { id: String(req.params.outputId), sharedItemId: String(req.params.id), userId },
    });
    if (!existing) return res.status(404).json({ success: false, code: "NOT_FOUND", error: "Output not found" });

    const prevPayload = existing.payloadJson && typeof existing.payloadJson === "object" ? existing.payloadJson : {};
    const nextPayload = { ...prevPayload };
    if (typeof req.body?.script === "string") {
      const cleaned = req.body.script.trim().slice(0, 12000);
      nextPayload.script = cleaned;
      nextPayload.lines = cleaned.split(/\n+/).map((s: string) => s.trim()).filter(Boolean).slice(0, 60);
    }
    if (typeof req.body?.caption === "string") nextPayload.caption = req.body.caption.slice(0, 2200);
    if (req.body?.slides !== undefined) {
      const validSlides = z.array(CarouselSlideSpecSchema).min(3).max(10).safeParse(req.body.slides);
      if (!validSlides.success) {
        return res.status(400).json({ success: false, code: "INVALID_SLIDES", error: "Slides must contain 3 to 10 valid carousel slide specs." });
      }
      nextPayload.slides = validSlides.data;
      nextPayload.slideCount = validSlides.data.length;
    }

    const updated = await db().sharedContentOutput.update({
      where: { id: existing.id },
      data: {
        ...(typeof req.body?.title === "string" && req.body.title.trim() ? { title: req.body.title.trim().slice(0, 160) } : {}),
        payloadJson: nextPayload,
      },
    });
    return res.json({ success: true, output: updated });
  } catch (err) {
    return sendRouteError(res, err, "shared-content:patch-output");
  }
});

// POST /api/v1/social-media/shared-content/bulk-delete
router.post("/bulk-delete", async (req: Request, res: Response) => {
  try {
    const userId = userOfRequest(req);
    if (!userId) return res.status(401).json({ success: false, code: "UNAUTHORIZED", error: "Authentication required" });

    const scopeProjectId = requestedProjectId(req);
    const rawIds = Array.isArray(req.body?.ids) ? req.body.ids : [];
    const ids = Array.from(new Set(rawIds.map((v: unknown) => String(v || "").trim()).filter(Boolean)));
    if (ids.length === 0) return res.json({ success: true, deletedCount: 0, deletedIds: [] });

    const items = await db().sharedContentItem.findMany({
      where: { id: { in: ids }, userId, ...(scopeProjectId ? { projectId: scopeProjectId } : {}) },
    });
    if (!Array.isArray(items) || items.length === 0) {
      return res.json({ success: true, deletedCount: 0, deletedIds: [] });
    }

    const ownedIds: string[] = [];
    const intelligenceIds: string[] = [];
    for (const it of items) {
      ownedIds.push(it.id);
      if (it.intelligenceId) intelligenceIds.push(it.intelligenceId);
      if (it.bridgeDir) {
        try {
          fs.rmSync(it.bridgeDir, { recursive: true, force: true });
        } catch {}
      }
    }

    if (intelligenceIds.length > 0) {
      try {
        await db().postVideoIntelligence?.deleteMany?.({ where: { id: { in: intelligenceIds }, userId } });
      } catch {}
    }

    await db().sharedContentItem.deleteMany({
      where: { id: { in: ownedIds }, userId },
    });
    return res.json({ success: true, deletedCount: ownedIds.length, deletedIds: ownedIds });
  } catch (err) {
    return sendRouteError(res, err, "shared-content:bulk-delete");
  }
});

// DELETE /api/v1/social-media/shared-content/:id
router.delete("/:id", async (req: Request, res: Response) => {
  try {
    const userId = userOfRequest(req);
    if (!userId) return res.status(401).json({ success: false, code: "UNAUTHORIZED", error: "Authentication required" });

    const scopeProjectId = requestedProjectId(req);
    const existing = await db().sharedContentItem.findFirst({
      where: { id: String(req.params.id), userId, ...(scopeProjectId ? { projectId: scopeProjectId } : {}) },
    });
    if (!existing) return res.status(404).json({ success: false, code: "NOT_FOUND", error: "Shared content item not found" });

    if (existing.bridgeDir) {
      try {
        fs.rmSync(existing.bridgeDir, { recursive: true, force: true });
      } catch {}
    }
    if (existing.intelligenceId) {
      try {
        await db().postVideoIntelligence?.deleteMany?.({ where: { id: existing.intelligenceId, userId } });
      } catch {}
    }
    await db().sharedContentItem.delete({ where: { id: existing.id } });
    return res.json({ success: true, deletedId: existing.id });
  } catch (err) {
    return sendRouteError(res, err, "shared-content:delete");
  }
});

// ─── Dev/Testing Visual Analysis Bridge (strictly disabled outside SHARED_VISION_MODE=bridge) ──
router.get("/:id/bridge-frames", async (req: Request, res: Response) => {
  if (!isBridgeAuthorized(req)) {
    return res.status(404).json({ success: false, code: "DISABLED", error: "Vision bridge mode is disabled." });
  }
  const userId = userOfRequest(req);
  if (!userId) return res.status(401).json({ success: false, code: "UNAUTHORIZED", error: "Authentication required" });
  const item = await db().sharedContentItem.findFirst({ where: { id: String(req.params.id), userId } });
  if (!item || !item.bridgeDir || !fs.existsSync(item.bridgeDir)) {
    return res.status(404).json({ success: false, code: "NO_FRAMES", error: "No bridge frames available." });
  }
  const manifestPath = path.join(item.bridgeDir, "pending_manifest.json");
  const manifest = fs.existsSync(manifestPath) ? JSON.parse(fs.readFileSync(manifestPath, "utf8")) : { frames: [] };
  return res.json({ success: true, manifest });
});

router.post("/:id/bridge-analysis", async (req: Request, res: Response) => {
  if (!isBridgeAuthorized(req)) {
    return res.status(404).json({ success: false, code: "DISABLED", error: "Vision bridge mode is disabled." });
  }
  const userId = userOfRequest(req);
  if (!userId) return res.status(401).json({ success: false, code: "UNAUTHORIZED", error: "Authentication required" });

  const parsed = BridgeVisionInjectionSchema.safeParse(req.body || {});
  if (!parsed.success) {
    return res.status(400).json({ success: false, code: "INVALID_SHOTLOG", error: "Invalid visual analysis JSON." });
  }

  const item = await db().sharedContentItem.findFirst({ where: { id: String(req.params.id), userId } });
  if (!item) return res.status(404).json({ success: false, code: "NOT_FOUND", error: "Shared content item not found" });

  const shotLog = {
    version: "shotlog/1",
    overallVisualStyle: parsed.data.overallVisualStyle,
    shots: parsed.data.shots,
  };
  const brand = await loadBrandContext(userId, item.projectId);
  const analysis = await analyzeSharedPost({
    userId,
    platform: item.sourcePlatform,
    format: parsed.data.detectedFormat || item.sourceFormat,
    title: item.title || "Shared Content",
    authorHandle: item.authorHandle,
    transcript: item.transcript || "",
    slideTexts: Array.isArray(item.slideTextsJson) ? item.slideTextsJson : [],
    shotLog,
    brandContext: brand.text,
  });

  if (item.bridgeDir) {
    try {
      fs.rmSync(item.bridgeDir, { recursive: true, force: true });
    } catch {}
  }

  const updated = await db().sharedContentItem.update({
    where: { id: item.id },
    data: {
      sourceFormat: parsed.data.detectedFormat || item.sourceFormat,
      shotLogJson: shotLog,
      analysisJson: analysis,
      bridgeDir: null,
      visionModeUsed: "bridge",
      status: "ready",
      stage: "done",
      progress: 100,
    },
  });
  return res.json({ success: true, item: updated });
});

export default router;
