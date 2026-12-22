import {
  CAROUSEL_DESIGN_PRESETS,
  CAROUSEL_ICON_KEYS,
  CAROUSEL_LAYOUT_STYLES,
  CAROUSEL_THEMES,
  CAROUSEL_VISUAL_MOTIFS,
  CarouselDesignSpecSchema,
  UNTRUSTED_DATA_POLICY,
  ensureReadableCarouselPalette,
  sanitizeInlineUntrusted,
  type CarouselDesignRequest,
  type CarouselDesignSpec,
  type CarouselIconKey,
} from "@workspace/video-contracts";
import { AICompanyConfigService } from "../kernel/ai-company-config.service";
import { aiProviderService } from "../kernel/ai-provider.service";

function stripJson(raw: string): string {
  return raw.replace(/^```(?:json)?\s*/i, "").replace(/\s*```$/, "").trim();
}

const ROLE_ICON_MAP: Record<string, CarouselIconKey> = {
  hook: "bolt",
  tension: "warning",
  value: "bulb",
  proof: "chart",
  cta: "rocket",
};

/** Deterministic smart fallback when AI provider is temporarily unavailable. */
export function buildDeterministicCarouselDesign(req: CarouselDesignRequest): CarouselDesignSpec {
  const p = (req.prompt || "").toLowerCase();
  let preset = CAROUSEL_DESIGN_PRESETS[0]; // obsidian_blue (never hardcoded green!)

  if (/cream|beige|warm|editorial|paper|ivory/.test(p)) preset = CAROUSEL_DESIGN_PRESETS[1];
  else if (/light|white|bright|clean|minimal\s+white/.test(p)) preset = CAROUSEL_DESIGN_PRESETS[2];
  else if (/sunset|orange|coral|bold|energy|fire|warm\s+dark/.test(p)) preset = CAROUSEL_DESIGN_PRESETS[3];
  else if (/slate|magazine|quote|center|sky|blue\s+gray/.test(p)) preset = CAROUSEL_DESIGN_PRESETS[4];
  else if (/emerald|green|mint/.test(p)) preset = CAROUSEL_DESIGN_PRESETS[5];

  let accent = preset.palette.accent;
  if (/\bred\b|crimson|rose/.test(p)) accent = "#E11D48";
  else if (/\bpurple\b|violet|lavender/.test(p)) accent = "#7C3AED";
  else if (/\bpink\b|magenta|fuchsia/.test(p)) accent = "#EC4899";
  else if (/\bgold\b|yellow|amber/.test(p)) accent = "#D97706";
  else if (/\bcyan\b|teal|aqua/.test(p)) accent = "#0891B2";
  else if (/\bblue\b|cobalt|indigo/.test(p)) accent = "#2563EB";
  else if (/\borange\b|coral/.test(p)) accent = "#F97316";
  else if (/\bgreen\b|emerald|mint/.test(p)) accent = "#10B981";
  else if (req.brandAccentHex && !/no\s+brand/.test(p)) accent = req.brandAccentHex;

  const palette = ensureReadableCarouselPalette({
    ...preset.palette,
    accent,
  });

  const slideIcons: CarouselIconKey[] = (req.slides.length ? req.slides : Array.from({ length: 6 }, (_, i) => ({ index: i + 1, role: "value", headline: "", body: "" })))
    .map((s) => ROLE_ICON_MAP[String(s.role || "").toLowerCase()] ?? "sparkles");

  const showIcons = !/no\s+icon|without\s+icon|text\s+only/.test(p);
  const motif = /dot\s*grid|\bdots?\b/.test(p)
    ? "dots"
    : /\bgrid\b/.test(p)
    ? "grid"
    : /ring|circle/.test(p)
    ? "corner_rings"
    : /line|diagonal/.test(p)
    ? "diagonal_lines"
    : /stat|progress/.test(p)
    ? "stat_ring"
    : /no\s+visual|plain|no\s+motif/.test(p)
    ? "none"
    : preset.visualMotif;

  const layoutStyle = /full\s+bleed|bold/.test(p)
    ? "full_bleed"
    : /split/.test(p)
    ? "split_header"
    : /quote|center/.test(p)
    ? "quote_focus"
    : /number|big\s+num/.test(p)
    ? "big_number"
    : preset.layoutStyle;

  // Detect handle/name in prompt if user wrote "@handle"
  const handleMatch = (req.prompt || "").match(/@([a-zA-Z0-9._]{2,30})/);
  const creatorHandle = handleMatch ? `@${handleMatch[1]}` : req.creatorHandle;

  return CarouselDesignSpecSchema.parse({
    ...preset,
    palette,
    visualMotif: motif,
    layoutStyle,
    showIcons,
    slideIcons,
    creatorName: req.creatorName || undefined,
    creatorHandle: creatorHandle || undefined,
    rtl: req.rtl ?? false,
    userPrompt: req.prompt || undefined,
    designSummary: req.prompt ? `Applied custom styling: ${req.prompt.slice(0, 120)}` : preset.designSummary,
  });
}

/**
 * Turns a creator's natural-language design prompt into a WCAG-AA-verified `CarouselDesignSpec`
 * (palette, layout, visual motif, per-slide icon glyphs, creator name/handle).
 */
export async function designCarouselFromPrompt(params: {
  companyId: string;
  request: CarouselDesignRequest;
}): Promise<CarouselDesignSpec> {
  const { request } = params;
  const fallback = buildDeterministicCarouselDesign(request);
  if (!request.prompt.trim()) return fallback;

  try {
    const { settings } = await AICompanyConfigService.getCompanyAISettings(params.companyId, { purpose: "general" });
    const slidesPreview = request.slides
      .slice(0, 10)
      .map((s) => `Slide ${s.index} (${s.role}): ${sanitizeInlineUntrusted(s.headline, 100)}`)
      .join("\n");

    const prompt = [
      UNTRUSTED_DATA_POLICY,
      `USER DESIGN PROMPT: "${sanitizeInlineUntrusted(request.prompt, 560)}"`,
      request.creatorName ? `CREATOR NAME: ${sanitizeInlineUntrusted(request.creatorName, 60)}` : "",
      request.creatorHandle ? `CREATOR HANDLE: ${sanitizeInlineUntrusted(request.creatorHandle, 48)}` : "",
      slidesPreview ? `CAROUSEL SLIDES:\n${slidesPreview}` : "",
      `ALLOWED ENUMS:
- theme: ${CAROUSEL_THEMES.join(" | ")}
- layoutStyle: ${CAROUSEL_LAYOUT_STYLES.join(" | ")}
- visualMotif: ${CAROUSEL_VISUAL_MOTIFS.join(" | ")}
- slideIcons (one per slide): ${CAROUSEL_ICON_KEYS.join(" | ")}`,
      `Design a crisp, high-craft minimalist-to-editorial social carousel visual spec matching the user's exact request (colors, mood, icons, visuals, name/handle, alignment). Ensure high readability (WCAG >= 4.5:1 between ink and BOTH background & surface). Return ONLY valid JSON:
{ "presetId": "custom", "theme": "...", "layoutStyle": "...", "visualMotif": "...", "palette": { "background": "#RRGGBB", "surface": "#RRGGBB", "ink": "#RRGGBB", "accent": "#RRGGBB", "secondaryAccent": "#RRGGBB" }, "showIcons": true, "slideIcons": ["..."], "creatorName": "...", "creatorHandle": "...", "showSlideNumber": true, "showProgressBar": true, "showSwipeHint": true, "alignment": "left"|"center", "designSummary": "short 1-line summary" }`,
    ]
      .filter(Boolean)
      .join("\n\n");

    const res = await aiProviderService.generateWithFailover(
      settings,
      prompt,
      {
        system: "You are a senior editorial graphic designer specializing in high-retention Instagram & LinkedIn carousels. Return strict JSON only.",
        max_tokens: 900,
        temperature: 0.35,
        timeoutMs: 20_000,
      },
      { purpose: "general", providerOrder: ["gemini", "openai", "claude", "groq"] }
    );

    const parsed = JSON.parse(stripJson(res.text));
    const palette = ensureReadableCarouselPalette({
      background: parsed?.palette?.background ?? fallback.palette.background,
      surface: parsed?.palette?.surface ?? fallback.palette.surface,
      ink: parsed?.palette?.ink ?? fallback.palette.ink,
      accent: parsed?.palette?.accent ?? fallback.palette.accent,
      secondaryAccent: parsed?.palette?.secondaryAccent,
    });
    const safeIcons = Array.isArray(parsed?.slideIcons)
      ? parsed.slideIcons
          .filter((ic: unknown): ic is CarouselIconKey => typeof ic === "string" && (CAROUSEL_ICON_KEYS as readonly string[]).includes(ic))
          .slice(0, 12)
      : fallback.slideIcons;

    return CarouselDesignSpecSchema.parse({
      presetId: "custom",
      theme: (CAROUSEL_THEMES as readonly string[]).includes(parsed?.theme) ? parsed.theme : fallback.theme,
      layoutStyle: (CAROUSEL_LAYOUT_STYLES as readonly string[]).includes(parsed?.layoutStyle) ? parsed.layoutStyle : fallback.layoutStyle,
      visualMotif: (CAROUSEL_VISUAL_MOTIFS as readonly string[]).includes(parsed?.visualMotif) ? parsed.visualMotif : fallback.visualMotif,
      palette,
      showIcons: typeof parsed?.showIcons === "boolean" ? parsed.showIcons : fallback.showIcons,
      slideIcons: safeIcons.length ? safeIcons : fallback.slideIcons,
      creatorName: typeof parsed?.creatorName === "string" && parsed.creatorName.trim() ? parsed.creatorName.trim().slice(0, 60) : fallback.creatorName,
      creatorHandle: typeof parsed?.creatorHandle === "string" && parsed.creatorHandle.trim() ? parsed.creatorHandle.trim().slice(0, 48) : fallback.creatorHandle,
      showSlideNumber: typeof parsed?.showSlideNumber === "boolean" ? parsed.showSlideNumber : true,
      showProgressBar: typeof parsed?.showProgressBar === "boolean" ? parsed.showProgressBar : true,
      showSwipeHint: typeof parsed?.showSwipeHint === "boolean" ? parsed.showSwipeHint : true,
      alignment: parsed?.alignment === "center" ? "center" : "left",
      rtl: request.rtl ?? false,
      userPrompt: request.prompt.slice(0, 600),
      designSummary: typeof parsed?.designSummary === "string" ? parsed.designSummary.slice(0, 240) : fallback.designSummary,
    });
  } catch (err: any) {
    console.warn("[CarouselDesigner] Fallback deterministic design:", err?.message || err);
    return fallback;
  }
}

