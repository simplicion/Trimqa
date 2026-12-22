import {
  ContentTransformResponseSchema,
  UNTRUSTED_DATA_POLICY,
  fenceUntrusted,
  sanitizeInlineUntrusted,
  type ContentTransformRequest,
  type ContentTransformResponse,
} from "@workspace/video-contracts";
import { AICompanyConfigService } from "../kernel/ai-company-config.service";
import { aiProviderService } from "../kernel/ai-provider.service";
import { buildLanguageDirective, detectLanguageFromInstruction } from "./multilingual";

function stripJson(raw: string): string {
  return raw.replace(/^```(?:json)?\s*/i, "").replace(/\s*```$/, "").trim();
}

function shapeGuideFor(contentType: ContentTransformRequest["contentType"]): string {
  switch (contentType) {
    case "video_script":
      return `Preserve JSON shape inside "updatedContent": { "title": string, "hook": string, "script": string, "lines": string[], "estimatedDurationSec": number, "caption": string, "hashtags": string[], "cta": string }.`;
    case "carousel":
      return `Preserve JSON shape inside "updatedContent": { "title": string, "caption": string, "hashtags": string[], "slideCount": number, "slides": [{ "index": number, "role": "hook"|"tension"|"value"|"proof"|"cta", "headline": string, "body": string, "visualPrompt": string, "emphasisWord"?: string }] }.`;
    case "calendar_piece":
      return `Preserve JSON shape inside "updatedContent": { "headline": string, "adCopyFull": string, "videoScriptOrHooks": string, "callToAction": string, "hashtags": string[], "visualAssetsBrief": string }. Only update fields that exist or make sense for this piece.`;
    case "caption":
      return `Preserve JSON shape inside "updatedContent": { "caption": string, "hashtags": string[], "cta": string }.`;
    case "text_post":
    default:
      return `Preserve JSON shape inside "updatedContent": { "title": string, "content": string, "hashtags": string[], "cta": string }.`;
  }
}

/**
 * Universal AI Rewrite / Translate / Customize engine for ANY generated asset across Trimqa.
 * Zero hardcoding: supports arbitrary natural-language instructions AND optional structured language specs.
 */
export async function transformContentWithAI(params: {
  companyId: string;
  request: ContentTransformRequest;
  brandContext?: string;
}): Promise<ContentTransformResponse> {
  const { request } = params;
  const inferredLang = request.targetLanguage ?? detectLanguageFromInstruction(request.instruction);
  const format =
    request.contentType === "video_script"
      ? "video"
      : request.contentType === "carousel"
      ? "carousel"
      : "textPost";

  const langBlock = inferredLang
    ? buildLanguageDirective(inferredLang, format)
    : `OUTPUT LANGUAGE: Follow the user's instruction directly. If the instruction asks for a language/script change (e.g., Hinglish, Tenglish, Hindi, Marathi, French, Spanish, Telugu in English letters), write fluently and natively in that language/script — strictly Roman letters for "-lish" mixes. Otherwise preserve the current content's existing language.`;

  const currentJson = JSON.stringify(request.currentContent ?? {}).slice(0, 14_000);
  const fenced = fenceUntrusted("document", currentJson, { label: "current_content", maxChars: 14_000 });

  const prompt = [
    UNTRUSTED_DATA_POLICY,
    langBlock,
    params.brandContext ? `OPTIONAL BRAND VOICE CONTEXT (apply only if instruction does not conflict):\n${params.brandContext}` : "",
    `USER INSTRUCTION:\n${sanitizeInlineUntrusted(request.instruction, 1200)}`,
    `CURRENT ${request.contentType.toUpperCase()} JSON:\n${fenced.block}`,
    shapeGuideFor(request.contentType),
    `Return ONLY strict JSON matching:\n{ "summary": "1 short sentence describing what changed", "contentType": "${request.contentType}", "detectedLanguage": "language name e.g. Tenglish / Hinglish / English / Marathi", "updatedContent": { ... } }`,
  ]
    .filter(Boolean)
    .join("\n\n");

  const { settings } = await AICompanyConfigService.getCompanyAISettings(params.companyId, { purpose: "general" });
  const res = await aiProviderService.generateWithFailover(
    settings,
    prompt,
    {
      system:
        "You are a senior multilingual social media editor and scriptwriter. You apply the user's exact edit, tone, hook, structure, or translation/transliteration request fluently with zero fluff or meta-commentary. Keep all JSON keys in English and return valid JSON only.",
      max_tokens: 2800,
      temperature: 0.35,
      timeoutMs: 32_000,
    },
    { purpose: "general", providerOrder: ["gemini", "openai", "claude", "groq"] }
  );

  const parsed = JSON.parse(stripJson(res.text));
  return ContentTransformResponseSchema.parse({
    summary: String(parsed?.summary || "Updated content.").slice(0, 240),
    contentType: request.contentType,
    detectedLanguage: typeof parsed?.detectedLanguage === "string" ? parsed.detectedLanguage.slice(0, 60) : undefined,
    updatedContent: parsed?.updatedContent && typeof parsed.updatedContent === "object" ? parsed.updatedContent : {},
  });
}
