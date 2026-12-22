import { Router, type Request, type Response } from "express";
import { z } from "zod";
import { CAPTION_TEMPLATES, CaptionOverridesSchema } from "@workspace/video-contracts";

const PublishPresetSchema = z.object({
  name: z.string().trim().min(2).max(40),
  handle: z.string().trim().min(2).max(32).regex(/^@?[a-zA-Z0-9._-]+$/),
  templateId: z.string().trim().min(2).max(60),
  overrides: CaptionOverridesSchema.optional().default({}),
});

export interface CommunityPresetRecord {
  id: string;
  name: string;
  handle: string;
  templateId: string;
  overrides: Record<string, unknown>;
  likes: number;
  isNew: boolean;
  createdAt: string;
}

const BUILTIN_IDS = new Set(CAPTION_TEMPLATES.map((t) => t.id));

const STARTER_COMMUNITY: CommunityPresetRecord[] = [
  {
    id: "comm_founder_clean",
    name: "Founder Daily",
    handle: "@trimqa",
    templateId: "FOUNDER_PUNCH",
    overrides: { colors: { active: "#10B981" } },
    likes: 128,
    isNew: true,
    createdAt: "2026-12-23T00:00:00.000Z",
  },
  {
    id: "comm_hyderabad_tenglish",
    name: "Deccan Pop",
    handle: "@trimqa",
    templateId: "SOUTHERN_BOLD",
    overrides: { colors: { active: "#38BDF8" } },
    likes: 94,
    isNew: true,
    createdAt: "2026-12-23T00:00:00.000Z",
  },
  {
    id: "comm_mumbai_reels",
    name: "Saffron Punch",
    handle: "@trimqa",
    templateId: "MUMBAI_STUDIO",
    overrides: { colors: { active: "#FB923C" } },
    likes: 112,
    isNew: false,
    createdAt: "2026-12-23T00:00:00.000Z",
  },
  {
    id: "comm_midnight_minimal",
    name: "Midnight Clean",
    handle: "@trimqa",
    templateId: "LIQUID_GLASS",
    overrides: { colors: { active: "#E0F2FE" } },
    likes: 87,
    isNew: false,
    createdAt: "2026-12-23T00:00:00.000Z",
  },
  {
    id: "comm_cinema_story",
    name: "Storyteller Bar",
    handle: "@trimqa",
    templateId: "CINEMA_BAR",
    overrides: { case: "none" },
    likes: 76,
    isNew: false,
    createdAt: "2026-12-23T00:00:00.000Z",
  },
  {
    id: "comm_dev_notes",
    name: "Builder Log",
    handle: "@trimqa",
    templateId: "SCRIBBLE_MONO",
    overrides: { colors: { active: "#A78BFA" } },
    likes: 65,
    isNew: true,
    createdAt: "2026-12-23T00:00:00.000Z",
  },
];

// Bounded in-memory community submissions (JSON-only, zero executable code).
const communityStore: CommunityPresetRecord[] = [...STARTER_COMMUNITY];
const MAX_COMMUNITY_ITEMS = 200;

export function createCaptionTemplatesRouter(): Router {
  const router = Router();

  /**
   * GET /api/v1/social-media/caption-templates
   * Serves versioned built-in metadata + community presets so Trimqa can push
   * fresh templates without waiting for a Play Store / App Store release.
   */
  router.get("/", (_req: Request, res: Response) => {
    res.json({
      success: true,
      version: "2026-12-23.1",
      builtInCount: CAPTION_TEMPLATES.length,
      templates: CAPTION_TEMPLATES.map((t) => ({
        id: t.id,
        name: t.name,
        description: t.description,
        mood: t.mood,
        energy: t.energy,
        bestFor: t.bestFor,
        languages: t.languages,
      })),
      community: communityStore.slice(0, 60),
    });
  });

  /**
   * POST /api/v1/social-media/caption-templates
   * Publishes a safe JSON-only community preset with @handle attribution.
   */
  router.post("/", (req: Request, res: Response) => {
    const parsed = PublishPresetSchema.safeParse(req.body);
    if (!parsed.success) {
      res.status(400).json({
        success: false,
        error: "Invalid preset payload",
        issues: parsed.error.issues.map((i) => ({ path: i.path.join("."), message: i.message })),
      });
      return;
    }
    const { name, handle, templateId, overrides } = parsed.data;
    if (!BUILTIN_IDS.has(templateId as (typeof CAPTION_TEMPLATES)[number]["id"])) {
      res.status(400).json({ success: false, error: `Unknown base templateId: ${templateId}` });
      return;
    }
    const normalizedHandle = handle.startsWith("@") ? handle : `@${handle}`;
    const record: CommunityPresetRecord = {
      id: `comm_${Date.now()}_${Math.random().toString(36).slice(2, 7)}`,
      name,
      handle: normalizedHandle,
      templateId,
      overrides: overrides as Record<string, unknown>,
      likes: 1,
      isNew: true,
      createdAt: new Date().toISOString(),
    };
    communityStore.unshift(record);
    if (communityStore.length > MAX_COMMUNITY_ITEMS) {
      communityStore.length = MAX_COMMUNITY_ITEMS;
    }
    res.status(201).json({ success: true, preset: record });
  });

  return router;
}

export default createCaptionTemplatesRouter();
