import { z } from "zod";
import { Scene2DSchema } from "./scene2d.schema";
import { ContentLanguageSpecSchema } from "./content-languages";
import { CarouselDesignSpecSchema } from "./carousel-design.schema";

export const SHARED_PLATFORMS = [
  "youtube",
  "instagram",
  "facebook",
  "linkedin",
  "unknown",
] as const;
export const SharedPlatformSchema = z.enum(SHARED_PLATFORMS);
export type SharedPlatform = z.infer<typeof SharedPlatformSchema>;

export const SHARED_FORMATS = [
  "reel",
  "video",
  "carousel",
  "text_post",
  "image",
  "unknown",
] as const;
export const SharedFormatSchema = z.enum(SHARED_FORMATS);
export type SharedFormat = z.infer<typeof SharedFormatSchema>;

export const SHARED_STATUSES = [
  "queued",
  "extracting",
  "analyzing",
  "awaiting_vision_bridge",
  "ready",
  "failed",
] as const;
export const SharedStatusSchema = z.enum(SHARED_STATUSES);
export type SharedStatus = z.infer<typeof SharedStatusSchema>;

export const SHARED_OUTPUT_TYPES = [
  "reel_script",
  "tutorial_script",
  "carousel",
  "text_post",
  "blueprint_2d",
  "video_2d",
] as const;
export const SharedOutputTypeSchema = z.enum(SHARED_OUTPUT_TYPES);
export type SharedOutputType = z.infer<typeof SharedOutputTypeSchema>;

export const SharedContentIngestSchema = z.object({
  projectId: z.string().min(1),
  url: z.string().max(2048).optional(),
  sharedText: z.string().max(20000).optional(),
  sourceHint: SharedPlatformSchema.optional(),
  formatHint: SharedFormatSchema.optional(),
});
export type SharedContentIngestInput = z.infer<typeof SharedContentIngestSchema>;

export const PostAnalysisBeatSchema = z.object({
  label: z.string().min(1).max(60),
  startSec: z.number().nonnegative().optional(),
  endSec: z.number().nonnegative().optional(),
  summary: z.string().min(1).max(300),
});

export const PostAnalysisSchema = z.object({
  title: z.string().min(1).max(160),
  summary: z.string().min(1).max(800),
  hook: z.string().max(300).default(""),
  hookScore: z.number().int().min(0).max(100).default(70),
  coreAngle: z.string().max(400).default(""),
  visualStyle: z.string().max(400).default("Unknown (text-only analysis)"),
  pacing: z.string().max(240).default("Balanced"),
  tone: z.string().max(120).default("Direct"),
  whyItWorks: z.array(z.string().max(240)).max(6).default([]),
  beats: z.array(PostAnalysisBeatSchema).max(12).default([]),
  suggestedAngles: z.array(z.string().max(200)).max(5).default([]),
  recommendedFormat: z.enum(["reel_script", "tutorial_script", "carousel", "text_post"]).default("reel_script"),
  recommendedSlideCount: z.number().int().min(3).max(10).default(6),
  hasVisualAnalysis: z.boolean().default(false),
});
export type PostAnalysis = z.infer<typeof PostAnalysisSchema>;

export const RepurposeRequestSchema = z.object({
  targetFormat: z.enum(["reel_script", "tutorial_script", "carousel", "text_post"]),
  slideCount: z.number().int().min(3).max(10).optional(),
  angle: z.string().max(300).optional(),
  instructions: z.string().max(1000).optional(),
  targetPlatforms: z.array(z.string().max(40)).max(6).optional(),
  durationSec: z.number().int().min(12).max(180).optional(),
  /** Default keeps the shared post's exact topic & improves it; adapt_to_brand shifts it into the active project. */
  topicMode: z.enum(["keep_original", "adapt_to_brand"]).default("keep_original"),
  /** Optional explicit output language override; falls back to the project's per-format language setting. */
  language: ContentLanguageSpecSchema.optional(),
  /** Optional carousel design prompt applied when generating a carousel. */
  designPrompt: z.string().max(600).optional(),
});
export type RepurposeRequest = z.infer<typeof RepurposeRequestSchema>;

export const CarouselSlideSpecSchema = z.object({
  index: z.number().int().min(1),
  role: z.enum(["hook", "tension", "value", "proof", "cta"]),
  headline: z.string().min(1).max(140),
  body: z.string().max(400),
  visualPrompt: z.string().max(500),
  emphasisWord: z.string().max(40).optional(),
});
export type CarouselSlideSpec = z.infer<typeof CarouselSlideSpecSchema>;

export const ScriptOutputPayloadSchema = z.object({
  title: z.string().min(1).max(160),
  hook: z.string().max(300),
  script: z.string().min(1).max(12000),
  lines: z.array(z.string().max(300)).min(1).max(60),
  estimatedDurationSec: z.number().int().min(8).max(300),
  caption: z.string().max(2200).default(""),
  hashtags: z.array(z.string().max(60)).max(15).default([]),
  cta: z.string().max(240).default(""),
});

export const RenderedCarouselSlideSchema = z.object({
  index: z.number().int().min(1),
  key: z.string().min(1).max(320),
  url: z.string().min(1).max(1024),
});
export type RenderedCarouselSlide = z.infer<typeof RenderedCarouselSlideSchema>;

export const CarouselOutputPayloadSchema = z.object({
  title: z.string().min(1).max(160),
  caption: z.string().max(2200).default(""),
  hashtags: z.array(z.string().max(60)).max(15).default([]),
  slideCount: z.number().int().min(3).max(10),
  slides: z.array(CarouselSlideSpecSchema).min(3).max(10),
  designSpec: CarouselDesignSpecSchema.optional(),
  renderedSlides: z.array(RenderedCarouselSlideSchema).max(12).optional(),
});

export const SceneDirectionCardSchema = z.object({
  sceneIndex: z.number().int().min(1),
  startMs: z.number().int().nonnegative(),
  endMs: z.number().int().positive(),
  read: z.string().min(1).max(200),
  layout: z.string().min(1).max(120),
  cardVisuals: z.string().min(1).max(320),
  motionChoreography: z.string().min(1).max(320),
  easing: z.enum(["easeOutCubic", "easeOutBack", "spring", "easeInOutCubic", "easeInQuad"]),
  exitEasing: z.enum(["easeInQuad", "easeInOutCubic"]).default("easeInQuad"),
  staggerMs: z.number().int().min(80).max(260).default(140),
  idleBreathing: z.boolean().default(true),
  sfx: z.enum(["whoosh", "pop", "snap", "click", "chime", "none"]).default("pop"),
  spokenLine: z.string().max(300).default(""),
});

export const SceneBlueprint2DSchema = z.object({
  title: z.string().min(1).max(160),
  templateId: z.string().min(1).max(80),
  aspectRatio: z.enum(["9:16", "16:9", "1:1"]).default("9:16"),
  totalDurationMs: z.number().int().positive(),
  artDirection: z.string().min(1).max(600),
  palette: z.object({
    background: z.string().min(4).max(32),
    surface: z.string().min(4).max(32),
    ink: z.string().min(4).max(32),
    accent: z.string().min(4).max(32),
  }),
  narrationLines: z.array(z.string().max(300)).min(1).max(60),
  directionCards: z.array(SceneDirectionCardSchema).min(1).max(20),
  scenes: z.array(Scene2DSchema).min(1).max(20),
  captionTemplateId: z.string().default("SPOTLIGHT_WORD"),
  skillsApplied: z.array(z.string()).default(["2d-director-choreography"]),
});
export type SceneBlueprint2D = z.infer<typeof SceneBlueprint2DSchema>;

export const BridgeVisionInjectionSchema = z.object({
  shots: z.array(
    z.object({
      startMs: z.number().int().nonnegative(),
      endMs: z.number().int().positive(),
      description: z.string().min(1).max(500),
      framing: z.string().max(60).default("medium"),
      onScreenText: z.string().max(400).optional(),
      energy: z.enum(["low", "medium", "high"]).default("medium"),
      visualStyleCue: z.string().max(240).optional(),
    })
  ).min(1).max(40),
  overallVisualStyle: z.string().max(400).optional(),
  detectedFormat: SharedFormatSchema.optional(),
});
export type BridgeVisionInjection = z.infer<typeof BridgeVisionInjectionSchema>;
