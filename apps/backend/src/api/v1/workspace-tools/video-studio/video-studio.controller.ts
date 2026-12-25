import { Request, Response } from "express";
import { VideoStudioService } from "./video-studio.service";
import { MobileAIDirectRequestSchema, brandStyleDefaults, describeDirectorContext } from "@workspace/video-contracts";
import { loadDirectorContext } from "../../media-editor/director-context";

function userOf(req: any, res: Response): string | null {
  const userId = req.user?.id;
  if (!userId) {
    res.status(401).json({ success: false, error: "UNAUTHENTICATED", message: "Authentication required" });
    return null;
  }
  return String(userId);
}

export interface DirectorAgentOs {
  createEmitter(userId: string, projectId?: string): any;
  memoryContext(projectId: string, userId: string): Promise<string[]>;
  rememberPreferences(projectId: string, userId: string, prompt: string): Promise<unknown>;
}
let agentOsOverride: DirectorAgentOs | null = null;
export function setDirectorAgentOs(v: DirectorAgentOs | null) {
  agentOsOverride = v;
}
function directorAgentOs(): DirectorAgentOs {
  if (agentOsOverride) return agentOsOverride;
  const runs = require("@workspace/ai/agent-runs");
  const { AgentMemoryService } = require("@workspace/social-media");
  const memory = new AgentMemoryService();
  return {
    createEmitter: (userId, projectId) =>
      runs.createAgentRunEmitter({ store: runs.getDefaultAgentEventStore(), agent: "director", scope: projectId ? { userId, projectId } : null }),
    memoryContext: (projectId, userId) => memory.buildMemoryContext(projectId, userId, "director"),
    rememberPreferences: (projectId, userId, prompt) => memory.rememberPreferencesFrom(projectId, userId, prompt, "director"),
  };
}

function sendInternal(res: Response, scope: string, err: any) {
  console.error(`[VideoStudio] ${scope} failed:`, err?.message || err);
  return res.status(500).json({ success: false, error: "INTERNAL", message: "Unexpected error" });
}

export class VideoStudioController {
  static async listProjects(req: any, res: Response) {
    const userId = userOf(req, res);
    if (!userId) return;
    try {
      const projects = await VideoStudioService.listProjects(userId);
      return res.status(200).json({ success: true, data: projects });
    } catch (err: any) {
      return sendInternal(res, "listProjects", err);
    }
  }

  static async getProject(req: any, res: Response) {
    const userId = userOf(req, res);
    if (!userId) return;
    try {
      const project = await VideoStudioService.getProject(req.params.id, userId);
      if (!project) {
        return res.status(404).json({ success: false, error: "Project not found" });
      }
      return res.status(200).json({ success: true, data: project });
    } catch (err: any) {
      return sendInternal(res, "getProject", err);
    }
  }

  static async saveProject(req: any, res: Response) {
    const userId = userOf(req, res);
    if (!userId) return;
    try {
      const { id, name, editIR, templatePreset } = req.body;

      if (!name || !editIR) {
        return res.status(400).json({ success: false, error: "Missing name or editIR payload" });
      }

      const project = await VideoStudioService.saveProject(userId, {
        id,
        name,
        editIR,
        templatePreset,
      });

      return res.status(200).json({ success: true, data: project });
    } catch (err: any) {
      return sendInternal(res, "saveProject", err);
    }
  }

  static async executeAIDirector(req: any, res: Response) {
    if (req.body && typeof req.body === "object" && req.body.media !== undefined) {
      return VideoStudioController.executeMobileAIDirector(req, res);
    }
    const userId = userOf(req, res);
    if (!userId) return;
    try {
      const { prompt, stylePreset, telemetry, currentEditIR, availableAssets, selectedClipId, playheadSec, projectId, calendarPieceId, postId, history } = req.body;

      if (!prompt) {
        return res.status(400).json({ success: false, error: "Missing prompt parameter" });
      }

      const str = (v: any) => (typeof v === "string" && v.length > 0 && v.length <= 128 ? v : undefined);
      const ctx = await loadDirectorContext({ userId, projectId: str(projectId), calendarPieceId: str(calendarPieceId), postId: str(postId) }).catch(() => ({ warnings: [] as string[] }));
      const contextSections = (ctx as any).brand || (ctx as any).piece ? describeDirectorContext(ctx as any, brandStyleDefaults((ctx as any).brand)) : undefined;

      const socialProjectId = (ctx as any).brand?.projectId || str(projectId);
      const agentOs = directorAgentOs();
      const memoryContext = socialProjectId ? await agentOs.memoryContext(socialProjectId, userId).catch(() => []) : [];
      let finalContextSections = contextSections ? [...contextSections] : [];
      if (memoryContext.length) {
        finalContextSections.push(`## Project memory (this project only)`, ...memoryContext, ``);
      }

      const result = await VideoStudioService.executeAIDirector({
        contextSections: finalContextSections.length ? finalContextSections : undefined,
        prompt,
        userId,
        stylePreset,
        telemetry,
        currentEditIR,
        availableAssets,
        selectedClipId,
        playheadSec,
        history: Array.isArray(history) ? history.slice(-12) : undefined,
      });

      if (socialProjectId && prompt) {
        agentOs.rememberPreferences(socialProjectId, userId, prompt).catch((e: any) => console.warn("[AI Director] memory", e?.message || e));
      }

      return res.status(200).json({ success: true, data: result });
    } catch (err: any) {
      return sendInternal(res, "executeAIDirector", err);
    }
  }

  static async executeMobileAIDirector(req: any, res: Response) {
    const parsed = MobileAIDirectRequestSchema.safeParse(req.body);
    if (!parsed.success) {
      return res.status(400).json({
        success: false,
        error: "INVALID_REQUEST",
        issues: parsed.error.errors.map((e) => ({ path: e.path.join("."), message: e.message })),
      });
    }
    const userId = userOf(req, res);
    if (!userId) return;
    try {
      const { projectId, calendarPieceId, postId } = parsed.data;
      const context = await loadDirectorContext({ userId, projectId, calendarPieceId, postId });
      const socialProjectId = context.brand?.projectId;
      const agentOs = directorAgentOs();
      const events = agentOs.createEmitter(userId, socialProjectId);
      const memoryContext = socialProjectId ? await agentOs.memoryContext(socialProjectId, userId).catch(() => []) : [];
      const data = await VideoStudioService.executeMobileAIDirector(parsed.data, userId, context, { events, memoryContext });
      if (socialProjectId && parsed.data.prompt) {
        agentOs.rememberPreferences(socialProjectId, userId, parsed.data.prompt).catch((e: any) => console.warn("[AI Director] memory", e?.message || e));
      }
      return res.status(200).json({ success: true, data });
    } catch (err: any) {
      console.error("[AI Director][mobile]", err?.message || err);
      return res.status(500).json({ success: false, error: "AI_DIRECTOR_FAILED", message: "The AI Director could not process this request. Please try again." });
    }
  }

  static async generateFromPrompt(req: any, res: Response) {
    const userId = userOf(req, res);
    if (!userId) return;
    try {
      const { prompt, targetAspect, customStyleKey, skillId } = req.body;

      if (!prompt || typeof prompt !== "string") {
        return res.status(400).json({ success: false, error: "Prompt parameter is required" });
      }

      const result = await VideoStudioService.generateFromPrompt({
        prompt,
        userId,
        targetAspect,
        customStyleKey,
        skillId,
      });

      return res.status(200).json({ success: true, data: result });
    } catch (err: any) {
      if (err?.message?.includes("INSUFFICIENT_AI_CREDITS")) {
        return res.status(402).json({ success: false, error: "INSUFFICIENT_AI_CREDITS", message: "Not enough AI credits for this request." });
      }
      return sendInternal(res, "generateFromPrompt", err);
    }
  }
}
