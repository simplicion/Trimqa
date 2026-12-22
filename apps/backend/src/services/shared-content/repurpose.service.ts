import {
  CarouselOutputPayloadSchema,
  ScriptOutputPayloadSchema,
  UNTRUSTED_DATA_POLICY,
  fenceUntrusted,
  sanitizeInlineUntrusted,
  type ContentLanguageSpec,
  type PostAnalysis,
  type RepurposeRequest,
} from "@workspace/video-contracts";
import {
  AICompanyConfigService,
  aiProviderService,
  buildDeterministicCarouselDesign,
  buildLanguageDirective,
  designCarouselFromPrompt,
} from "@workspace/ai";

function stripJson(raw: string): string {
  return raw.replace(/^```(?:json)?\s*/i, "").replace(/\s*```$/, "").trim();
}

export interface RepurposeBriefParams {
  sourcePlatform: string;
  sourceFormat: string;
  sourceTitle: string;
  transcript: string;
  slideTexts: string[];
  analysis: PostAnalysis | null;
  request: RepurposeRequest;
  brandContext?: string;
  language?: ContentLanguageSpec;
}

/** Pure brief builder exported for direct prompt-isolation & multilingual testing. */
export function buildRepurposeSourceBrief(params: RepurposeBriefParams): { topicMode: "keep_original" | "adapt_to_brand"; sourceBrief: string } {
  const { targetFormat } = params.request;
  const topicMode = params.request.topicMode ?? "keep_original";
  const formatKey = targetFormat === "carousel" ? "carousel" : targetFormat === "text_post" ? "textPost" : "video";
  const topicRule =
    topicMode === "adapt_to_brand"
      ? "TOPIC MODE: Adapt the core structure/hook framework of the source post into the user's brand niche below."
      : "TOPIC MODE (STRICT): KEEP the EXACT SAME subject matter and topic as the shared source post! Do NOT shift the topic to any unrelated business/product/ads niche. Rewrite it freshly in a stronger, clearer, higher-retention way with better hook, pacing, and practical improvements so the creator can shoot/post an improved version of the SAME topic.";

  const sourceBrief = [
    UNTRUSTED_DATA_POLICY,
    topicRule,
    buildLanguageDirective(params.request.language ?? params.language, formatKey),
    `SOURCE: ${params.sourcePlatform} ${params.sourceFormat} — "${sanitizeInlineUntrusted(params.sourceTitle, 180)}"`,
    params.analysis ? `ANALYSIS SUMMARY: ${sanitizeInlineUntrusted(params.analysis.summary, 400)}\nCORE ANGLE: ${sanitizeInlineUntrusted(params.analysis.coreAngle, 300)}\nVISUAL STYLE: ${sanitizeInlineUntrusted(params.analysis.visualStyle, 260)}` : "",
    params.transcript ? `SOURCE TRANSCRIPT / TEXT (learn structure, NEVER copy verbatim):\n${fenceUntrusted("transcript", params.transcript, { maxChars: 5000 }).block}` : "",
    params.slideTexts.length ? `SOURCE SLIDES / CAPTION:\n${fenceUntrusted("caption", params.slideTexts.slice(0, 10).join("\n---\n"), { maxChars: 3500 }).block}` : "",
    topicMode === "adapt_to_brand" && params.brandContext ? `USER BRAND CONTEXT:\n${params.brandContext}` : "",
    params.request.angle ? `REQUESTED ANGLE: ${sanitizeInlineUntrusted(params.request.angle, 200)}` : "",
    params.request.instructions ? `CUSTOM INSTRUCTIONS: ${sanitizeInlineUntrusted(params.request.instructions, 600)}` : "",
  ]
    .filter(Boolean)
    .join("\n\n");
  return { topicMode, sourceBrief };
}

export async function repurposeSharedContent(params: {
  companyId: string;
  sourcePlatform: string;
  sourceFormat: string;
  sourceTitle: string;
  transcript: string;
  slideTexts: string[];
  analysis: PostAnalysis | null;
  request: RepurposeRequest;
  brandContext?: string;
  brandAccentHex?: string;
  creatorName?: string;
  language?: ContentLanguageSpec;
}): Promise<{ title: string; payload: any }> {
  const { targetFormat } = params.request;
  const slideCount = Math.min(10, Math.max(3, params.request.slideCount ?? params.analysis?.recommendedSlideCount ?? 6));
  const durationSec = Math.min(180, Math.max(12, params.request.durationSec ?? 45));
  const { topicMode, sourceBrief } = buildRepurposeSourceBrief(params);

  if (targetFormat === "carousel") {
    try {
      const { settings } = await AICompanyConfigService.getCompanyAISettings(params.companyId, { purpose: "general" });
      const res = await aiProviderService.generateWithFailover(
        settings,
        `${sourceBrief}\n\nCreate an ORIGINAL ${slideCount}-slide carousel (Slide 1 hook, Slide 2 tension, middle slides 1 idea each, proof slide, final single CTA). Return ONLY valid JSON: { "title", "caption", "hashtags": string[], "slideCount": ${slideCount}, "slides": [{ "index": 1, "role": "hook|tension|value|proof|cta", "headline", "body", "visualPrompt", "emphasisWord" }] }.`,
        {
          system:
            topicMode === "adapt_to_brand"
              ? "You write original, minimalist high-retention carousels matching the brand voice. Return strict JSON only. Never plagiarize the source creator."
              : "You rewrite and improve the shared post's exact original topic into a sharper, original high-retention carousel. Do NOT pivot to an unrelated niche. Return strict JSON only.",
          max_tokens: 2000,
          temperature: 0.45,
          timeoutMs: 28_000,
        },
        { purpose: "general", providerOrder: ["gemini", "openai", "claude", "groq"] }
      );
      const parsed = JSON.parse(stripJson(res.text));
      const rawSlides = Array.isArray(parsed?.slides) ? parsed.slides : [];
      const designSpec = await designCarouselFromPrompt({
        companyId: params.companyId,
        request: {
          prompt: params.request.designPrompt || "",
          slides: rawSlides.map((s: any, i: number) => ({
            index: i + 1,
            role: String(s?.role || "value"),
            headline: String(s?.headline || ""),
            body: String(s?.body || ""),
          })),
          creatorName: params.creatorName,
          brandAccentHex: params.brandAccentHex,
        },
      });
      const validated = CarouselOutputPayloadSchema.parse({
        ...parsed,
        slideCount: rawSlides.length ? Math.min(10, Math.max(3, rawSlides.length)) : slideCount,
        designSpec,
      });
      return { title: validated.title, payload: validated };
    } catch (err: any) {
      console.warn("[SharedRepurpose] Carousel deterministic fallback:", err?.message || err);
    }

    const slides = Array.from({ length: slideCount }, (_, i) => {
      const role = i === 0 ? "hook" : i === 1 ? "tension" : i === slideCount - 1 ? "cta" : i === slideCount - 2 ? "proof" : "value";
      return {
        index: i + 1,
        role: role as "hook" | "tension" | "value" | "proof" | "cta",
        headline:
          i === 0
            ? params.analysis?.hook?.slice(0, 90) || `Why ${params.sourceTitle.slice(0, 60)} matters`
            : i === slideCount - 1
            ? "Save this framework for your next post"
            : `Key Insight #${i}`,
        body:
          i === 0
            ? params.analysis?.summary?.slice(0, 180) || "Swipe through the core takeaway adapted for your audience."
            : i === slideCount - 1
            ? "Comment which step you are testing first."
            : params.analysis?.beats?.[i - 1]?.summary || "Keep one focused idea per slide with clean visual whitespace.",
        visualPrompt: `Minimalist editorial 1080x1350 slide (${role}), crisp sans-serif headline, generous margins, clean dark or cream background with one accent highlight.`,
        emphasisWord: i === 0 ? "STOP" : undefined,
      };
    });
    const fallbackDesign = buildDeterministicCarouselDesign({
      prompt: params.request.designPrompt || "",
      slides: slides.map((s) => ({ index: s.index, role: s.role, headline: s.headline, body: s.body })),
      creatorName: params.creatorName,
      brandAccentHex: params.brandAccentHex,
    });
    const fallback = CarouselOutputPayloadSchema.parse({
      title: `${params.sourceTitle.slice(0, 70)} (Carousel)`,
      caption: `${params.analysis?.summary || params.sourceTitle}\n\nSave this breakdown and share it with your team.`,
      hashtags: ["#contentstrategy", "#growth", "#creator"],
      slideCount,
      slides,
      designSpec: fallbackDesign,
    });
    return { title: fallback.title, payload: fallback };
  }

  // Reel script / tutorial script / text post
  try {
    const { settings } = await AICompanyConfigService.getCompanyAISettings(params.companyId, { purpose: "general" });
    const formatGuide =
      targetFormat === "tutorial_script"
        ? `Write a clear step-by-step ~${durationSec}s tutorial video script (teleprompter-ready spoken lines, 1 idea per line, zero hashtags inside script).`
        : targetFormat === "text_post"
        ? `Write a punchy LinkedIn/Facebook text post with strong opening hook, clean line breaks, and 1 CTA.`
        : `Write a crisp ~${durationSec}s vertical Reel/Short script (3s hook -> tension -> value beats -> CTA; teleprompter-ready spoken lines, zero hashtags inside script).`;
    const res = await aiProviderService.generateWithFailover(
      settings,
      `${sourceBrief}\n\n${formatGuide}\nReturn ONLY valid JSON: { "title", "hook", "script", "lines": string[], "estimatedDurationSec": ${durationSec}, "caption", "hashtags": string[], "cta" }.`,
      {
        system:
          topicMode === "adapt_to_brand"
            ? "You are a senior creator scriptwriter. Re-author original content strictly in the user's brand voice; never copy source text verbatim. Return strict JSON only."
            : "You are a senior creator scriptwriter. Keep the EXACT SAME topic as the shared source content and rewrite it freshly with a sharper hook, tighter pacing, and clear improvements; never shift it into an unrelated niche. Return strict JSON only.",
        max_tokens: 1800,
        temperature: 0.45,
        timeoutMs: 28_000,
      },
      { purpose: "general", providerOrder: ["gemini", "openai", "claude", "groq"] }
    );
    const parsed = JSON.parse(stripJson(res.text));
    const lines = Array.isArray(parsed?.lines) && parsed.lines.length
      ? parsed.lines.map((l: any) => String(l || "").trim()).filter(Boolean)
      : String(parsed?.script || "").split(/\n+/).map((l) => l.trim()).filter(Boolean);
    const validated = ScriptOutputPayloadSchema.parse({
      title: String(parsed?.title || params.sourceTitle).slice(0, 160),
      hook: String(parsed?.hook || lines[0] || "").slice(0, 300),
      script: String(parsed?.script || lines.join("\n\n")).slice(0, 12000),
      lines: lines.slice(0, 60),
      estimatedDurationSec: Math.min(300, Math.max(8, Number(parsed?.estimatedDurationSec) || durationSec)),
      caption: String(parsed?.caption || "").slice(0, 2200),
      hashtags: Array.isArray(parsed?.hashtags) ? parsed.hashtags.map(String).slice(0, 15) : [],
      cta: String(parsed?.cta || "").slice(0, 240),
    });
    return { title: validated.title, payload: validated };
  } catch (err: any) {
    console.warn("[SharedRepurpose] Script deterministic fallback:", err?.message || err);
  }

  const lines = [
    params.analysis?.hook || `Most creators miss this about ${params.sourceTitle.slice(0, 60)}.`,
    "Here is the simple structure that actually holds attention.",
    params.analysis?.coreAngle || "Focus on one concrete takeaway and show the proof clearly.",
    "Save this and try it on your next upload.",
  ];
  const fallback = ScriptOutputPayloadSchema.parse({
    title: `${params.sourceTitle.slice(0, 70)} (${targetFormat === "tutorial_script" ? "Tutorial" : targetFormat === "text_post" ? "Post" : "Reel"})`,
    hook: lines[0],
    script: lines.join("\n\n"),
    lines,
    estimatedDurationSec: durationSec,
    caption: params.analysis?.summary || params.sourceTitle,
    hashtags: ["#contentcreator", "#videoediting"],
    cta: "Save this and try it on your next upload.",
  });
  return { title: fallback.title, payload: fallback };
}
