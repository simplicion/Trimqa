import { Router, type Request, type Response } from "express";
import fs from "node:fs";
import path from "node:path";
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
    createdAt: "2026-12-20T00:00:00.000Z",
  },
  {
    id: "comm_hyderabad_tenglish",
    name: "Deccan Pop",
    handle: "@trimqa",
    templateId: "SOUTHERN_BOLD",
    overrides: { colors: { active: "#38BDF8" } },
    likes: 94,
    isNew: true,
    createdAt: "2026-12-20T00:00:00.000Z",
  },
  {
    id: "comm_mumbai_reels",
    name: "Saffron Punch",
    handle: "@trimqa",
    templateId: "MUMBAI_STUDIO",
    overrides: { colors: { active: "#FB923C" } },
    likes: 112,
    isNew: false,
    createdAt: "2026-12-20T00:00:00.000Z",
  },
  {
    id: "comm_midnight_minimal",
    name: "Midnight Clean",
    handle: "@trimqa",
    templateId: "LIQUID_GLASS",
    overrides: { colors: { active: "#E0F2FE" } },
    likes: 87,
    isNew: false,
    createdAt: "2026-12-20T00:00:00.000Z",
  },
  {
    id: "comm_cinema_story",
    name: "Storyteller Bar",
    handle: "@trimqa",
    templateId: "CINEMA_BAR",
    overrides: { case: "none" },
    likes: 76,
    isNew: false,
    createdAt: "2026-12-20T00:00:00.000Z",
  },
  {
    id: "comm_dev_notes",
    name: "Builder Log",
    handle: "@trimqa",
    templateId: "SCRIBBLE_MONO",
    overrides: { colors: { active: "#A78BFA" } },
    likes: 65,
    isNew: true,
    createdAt: "2026-12-20T00:00:00.000Z",
  },
];

const MAX_COMMUNITY_ITEMS = 200;
const RATE_LIMIT_WINDOW_MS = 60 * 60 * 1000;
const RATE_LIMIT_MAX_PER_WINDOW = 10;
const DUPLICATE_WINDOW_MS = 24 * 60 * 60 * 1000;

export interface CaptionTemplatesRouterOptions {
  /** Path to JSON file persisting community presets across EC2 restarts/deploys. */
  storeFile?: string;
}

function defaultStoreFile(): string {
  return process.env.CAPTION_PRESETS_FILE || path.join(process.cwd(), ".data", "community-caption-presets.json");
}

function loadCommunityStore(filePath: string): CommunityPresetRecord[] {
  try {
    if (!fs.existsSync(filePath)) return [...STARTER_COMMUNITY];
    const parsed = JSON.parse(fs.readFileSync(filePath, "utf8"));
    if (!Array.isArray(parsed)) return [...STARTER_COMMUNITY];
    const valid = parsed.filter(
      (r): r is CommunityPresetRecord =>
        r &&
        typeof r.id === "string" &&
        typeof r.name === "string" &&
        typeof r.handle === "string" &&
        typeof r.templateId === "string" &&
        BUILTIN_IDS.has(r.templateId as (typeof CAPTION_TEMPLATES)[number]["id"])
    );
    return valid.length > 0 ? valid.slice(0, MAX_COMMUNITY_ITEMS) : [...STARTER_COMMUNITY];
  } catch (err: any) {
    console.warn("[CaptionTemplates] Failed to read store file, using starters:", err?.message || err);
    return [...STARTER_COMMUNITY];
  }
}

function persistCommunityStore(filePath: string, items: CommunityPresetRecord[]): void {
  try {
    fs.mkdirSync(path.dirname(filePath), { recursive: true });
    const tmp = `${filePath}.${process.pid}.${Date.now()}.tmp`;
    fs.writeFileSync(tmp, JSON.stringify(items, null, 2), "utf8");
    fs.renameSync(tmp, filePath);
  } catch (err: any) {
    console.warn("[CaptionTemplates] Failed to persist store file:", err?.message || err);
  }
}

export function createCaptionTemplatesRouter(options: CaptionTemplatesRouterOptions = {}): Router {
  const router = Router();
  const storeFile = options.storeFile ?? defaultStoreFile();
  const communityStore: CommunityPresetRecord[] = loadCommunityStore(storeFile);
  const publishBuckets = new Map<string, number[]>();

  /**
   * GET /api/v1/social-media/caption-templates
   * Serves versioned built-in metadata + persistent community presets so Trimqa can push
   * fresh templates without waiting for a Play Store / App Store release.
   * Supports `?sort=popular` (default) or `?sort=new`.
   */
  router.get("/", (req: Request, res: Response) => {
    const sort = String(req.query?.sort || "popular").toLowerCase();
    const sorted = [...communityStore];
    if (sort === "new") {
      sorted.sort((a, b) => Date.parse(b.createdAt) - Date.parse(a.createdAt));
    } else {
      sorted.sort((a, b) => b.likes - a.likes || Date.parse(b.createdAt) - Date.parse(a.createdAt));
    }
    res.json({
      success: true,
      version: "2026-12-23.2",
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
      community: sorted.slice(0, 60),
    });
  });

  /**
   * POST /api/v1/social-media/caption-templates
   * Publishes a safe JSON-only community preset with @handle attribution, rate limiting,
   * duplicate suppression, and atomic disk persistence.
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
    const now = Date.now();
    const rateKey = `${req.ip || "local"}:${normalizedHandle.toLowerCase()}`;
    const recent = (publishBuckets.get(rateKey) ?? []).filter((ts) => now - ts < RATE_LIMIT_WINDOW_MS);
    if (recent.length >= RATE_LIMIT_MAX_PER_WINDOW) {
      res.status(429).json({ success: false, error: "Too many presets published recently. Try again later." });
      return;
    }
    const duplicate = communityStore.find(
      (p) =>
        p.handle.toLowerCase() === normalizedHandle.toLowerCase() &&
        p.name.toLowerCase() === name.toLowerCase() &&
        p.templateId === templateId &&
        now - Date.parse(p.createdAt) < DUPLICATE_WINDOW_MS
    );
    if (duplicate) {
      res.status(409).json({
        success: false,
        error: "This preset name was already published recently.",
        preset: duplicate,
      });
      return;
    }
    const record: CommunityPresetRecord = {
      id: `comm_${now}_${Math.random().toString(36).slice(2, 7)}`,
      name,
      handle: normalizedHandle,
      templateId,
      overrides: overrides as Record<string, unknown>,
      likes: 1,
      isNew: true,
      createdAt: new Date(now).toISOString(),
    };
    recent.push(now);
    publishBuckets.set(rateKey, recent);
    communityStore.unshift(record);
    if (communityStore.length > MAX_COMMUNITY_ITEMS) {
      communityStore.length = MAX_COMMUNITY_ITEMS;
    }
    persistCommunityStore(storeFile, communityStore);
    res.status(201).json({ success: true, preset: record });
  });

  return router;
}

export default createCaptionTemplatesRouter();
