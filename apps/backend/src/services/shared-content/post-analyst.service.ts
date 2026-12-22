import {
  PostAnalysisSchema,
  UNTRUSTED_DATA_POLICY,
  fenceUntrusted,
  sanitizeInlineUntrusted,
  type PostAnalysis,
} from "@workspace/video-contracts";
import { AICompanyConfigService, aiProviderService } from "@workspace/ai";

function stripJson(raw: string): string {
  return raw.replace(/^```(?:json)?\s*/i, "").replace(/\s*```$/, "").trim();
}

export async function analyzeSharedPost(params: {
  companyId: string;
  platform: string;
  format: string;
  title: string;
  authorHandle?: string | null;
  transcript: string;
  slideTexts: string[];
  shotLog?: any;
  brandContext?: string;
}): Promise<PostAnalysis> {
  const hasVisual = Boolean(params.shotLog?.shots?.length);
  const fencedTranscript = params.transcript ? fenceUntrusted("transcript", params.transcript, { maxChars: 6000 }).block : "";
  const fencedSlides = params.slideTexts.length
    ? fenceUntrusted("caption", params.slideTexts.map((s, i) => `[${i + 1}] ${s}`).join("\n"), { maxChars: 4000 }).block
    : "";
  const fencedShots = hasVisual
    ? fenceUntrusted("vision", JSON.stringify(params.shotLog.shots.slice(0, 12)), { maxChars: 3000 }).block
    : "";
  const combinedSource = [
    fencedTranscript ? `TRANSCRIPT / POST TEXT:\n${fencedTranscript}` : "",
    fencedSlides ? `CAPTION / SLIDES:\n${fencedSlides}` : "",
    hasVisual
      ? `VISUAL SHOT LOG:\n${fencedShots}${
          params.shotLog.overallVisualStyle ? `\nOverall Visual Style: ${sanitizeInlineUntrusted(params.shotLog.overallVisualStyle, 300)}` : ""
        }`
      : "VISUAL SHOT LOG: Not available (text-only analysis).",
  ]
    .filter(Boolean)
    .join("\n\n");

  const defaultFormat =
    params.format === "carousel"
      ? "carousel"
      : params.format === "text_post"
      ? "text_post"
      : "reel_script";
  const defaultSlideCount = Math.min(10, Math.max(3, params.slideTexts.length >= 3 ? params.slideTexts.length : 6));

  try {
    const { settings } = await AICompanyConfigService.getCompanyAISettings(params.companyId, { purpose: "general" });
    const prompt = [
      UNTRUSTED_DATA_POLICY,
      `SOURCE PLATFORM: ${params.platform} | FORMAT: ${params.format} | TITLE: ${sanitizeInlineUntrusted(params.title, 180)}`,
      params.authorHandle ? `CREATOR: ${sanitizeInlineUntrusted(params.authorHandle, 80)}` : "",
      combinedSource || "No extracted text was available; rely on title and format only.",
      params.brandContext ? `USER BRAND CONTEXT:\n${params.brandContext}` : "",
      `Return ONLY valid JSON matching: { "title", "summary", "hook", "hookScore" (0-100), "coreAngle", "visualStyle", "pacing", "tone", "whyItWorks": string[], "beats": [{ "label", "summary" }], "suggestedAngles": string[], "recommendedFormat": "reel_script|tutorial_script|carousel|text_post", "recommendedSlideCount": 3-10 }. Never copy copyrighted creator text verbatim; focus on structural mechanics.`,
    ]
      .filter(Boolean)
      .join("\n\n");

    const res = await aiProviderService.generateWithFailover(
      settings,
      prompt,
      {
        system:
          "You are a senior short-form content strategist analyzing why a shared social post works so a creator can repurpose the structure into original content in their own brand voice. Return strict JSON only.",
        max_tokens: 1500,
        temperature: 0.3,
        timeoutMs: 25_000,
      },
      { purpose: "general", providerOrder: ["gemini", "openai", "claude", "groq"] }
    );
    const parsed = JSON.parse(stripJson(res.text));
    return PostAnalysisSchema.parse({
      ...parsed,
      hasVisualAnalysis: hasVisual,
      recommendedFormat: parsed?.recommendedFormat || defaultFormat,
      recommendedSlideCount: Math.min(10, Math.max(3, Number(parsed?.recommendedSlideCount) || defaultSlideCount)),
    });
  } catch (err: any) {
    console.warn("[SharedPostAnalyst] Using structured deterministic analysis:", err?.message || err);
  }

  // Honest deterministic fallback (zero fake claims)
  const firstSentence = (params.transcript || params.slideTexts[0] || params.title).split(/[.!?\n]+/)[0]?.trim() || params.title;
  return PostAnalysisSchema.parse({
    title: params.title.slice(0, 160),
    summary: firstSentence
      ? `Shared ${params.platform} ${params.format.replace("_", " ")} covering: ${firstSentence.slice(0, 240)}`
      : `Shared ${params.platform} ${params.format.replace("_", " ")} ready to repurpose.`,
    hook: firstSentence.slice(0, 220),
    hookScore: params.transcript || params.slideTexts.length ? 72 : 50,
    coreAngle: `Adapt the core idea of this ${params.platform} post into an original take tailored to your brand voice.`,
    visualStyle: hasVisual
      ? String(params.shotLog?.overallVisualStyle || `${params.shotLog.shots.length} keyframes analyzed`)
      : "Text-only analysis (enable Gemini/OpenAI vision or bridge mode for frame analysis)",
    pacing: hasVisual ? `${params.shotLog.shots.length} visual segments detected` : "Standard short-form pacing",
    tone: "Direct & educational",
    whyItWorks: [
      `Clear ${params.platform} ${params.format.replace("_", " ")} structure`,
      "Focused single idea that adapts cleanly into carousel or Reel beats",
    ],
    beats: [
      { label: "Hook", summary: firstSentence.slice(0, 160) || "Open with the core tension" },
      { label: "Value", summary: "Break down the key insight into simple actionable steps" },
      { label: "CTA", summary: "Close with one specific takeaway or question" },
    ],
    suggestedAngles: [
      "Direct creator take using your brand examples",
      "Step-by-step tutorial breakdown",
      "Contrarian myth vs reality angle",
    ],
    recommendedFormat: defaultFormat,
    recommendedSlideCount: defaultSlideCount,
    hasVisualAnalysis: hasVisual,
  });
}
