import { z } from "zod";
import { ContentLanguageSpecSchema } from "./content-languages";

export const TRANSFORM_CONTENT_TYPES = [
  "video_script",
  "carousel",
  "text_post",
  "caption",
  "calendar_piece",
] as const;
export type TransformContentType = (typeof TRANSFORM_CONTENT_TYPES)[number];

export const ContentTransformRequestSchema = z.object({
  projectId: z.string().min(1).optional(),
  contentType: z.enum(TRANSFORM_CONTENT_TYPES),
  /** Free-text natural language edit/translate/rewrite instruction (never hardcoded). */
  instruction: z.string().min(2).max(1200),
  /** Optional explicit target language/script override; if omitted, AI infers from instruction or keeps current. */
  targetLanguage: ContentLanguageSpecSchema.optional(),
  /** Current asset payload — flexible shape matching the content type. */
  currentContent: z.record(z.string(), z.any()),
});
export type ContentTransformRequest = z.infer<typeof ContentTransformRequestSchema>;

export const ContentTransformResponseSchema = z.object({
  summary: z.string().max(240),
  contentType: z.enum(TRANSFORM_CONTENT_TYPES),
  updatedContent: z.record(z.string(), z.any()),
  detectedLanguage: z.string().max(60).optional(),
});
export type ContentTransformResponse = z.infer<typeof ContentTransformResponseSchema>;
