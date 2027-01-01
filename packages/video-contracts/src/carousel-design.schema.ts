import { z } from "zod";

export const CAROUSEL_ICON_KEYS = [
  "bolt",
  "chart",
  "warning",
  "check",
  "target",
  "sparkles",
  "bulb",
  "rocket",
  "shield",
  "code",
  "users",
  "clock",
  "flame",
  "layers",
  "arrow_up",
  "star",
  "lock",
  "dollar",
  "brain",
  "camera",
] as const;
export type CarouselIconKey = (typeof CAROUSEL_ICON_KEYS)[number];

export const CAROUSEL_VISUAL_MOTIFS = [
  "none",
  "dots",
  "grid",
  "orb_glow",
  "corner_rings",
  "diagonal_lines",
  "stat_ring",
  "progress_steps",
  "mesh_gradient",
  "paper_grain",
] as const;
export type CarouselVisualMotif = (typeof CAROUSEL_VISUAL_MOTIFS)[number];

export const CAROUSEL_LAYOUT_STYLES = [
  "classic_card",
  "full_bleed",
  "split_header",
  "quote_focus",
  "big_number",
  "swiss_editorial",
  "browser_frame",
  "sidebar_stripe",
  "minimal_pill",
  "comparison_box",
] as const;
export type CarouselLayoutStyle = (typeof CAROUSEL_LAYOUT_STYLES)[number];

export const CAROUSEL_THEMES = [
  "minimal_dark",
  "editorial_cream",
  "bold_contrast",
  "gradient_modern",
  "magazine_split",
  "grid_clean",
] as const;
export type CarouselTheme = (typeof CAROUSEL_THEMES)[number];

const HexColorSchema = z.string().regex(/^#[0-9A-Fa-f]{6}$/);

export const CarouselDesignPaletteSchema = z.object({
  background: HexColorSchema,
  surface: HexColorSchema,
  ink: HexColorSchema,
  accent: HexColorSchema,
  secondaryAccent: HexColorSchema.optional(),
});
export type CarouselDesignPalette = z.infer<typeof CarouselDesignPaletteSchema>;

export const CarouselDesignSpecSchema = z.object({
  presetId: z.string().max(48).default("obsidian_blue"),
  theme: z.enum(CAROUSEL_THEMES).default("minimal_dark"),
  layoutStyle: z.enum(CAROUSEL_LAYOUT_STYLES).default("classic_card"),
  visualMotif: z.enum(CAROUSEL_VISUAL_MOTIFS).default("orb_glow"),
  palette: CarouselDesignPaletteSchema,
  showIcons: z.boolean().default(true),
  /** Optional per-slide icon keys matching slide order (1-based array index = slide index - 1). */
  slideIcons: z.array(z.enum(CAROUSEL_ICON_KEYS)).max(12).default([]),
  creatorName: z.string().max(60).optional(),
  creatorHandle: z.string().max(48).optional(),
  showSlideNumber: z.boolean().default(true),
  showProgressBar: z.boolean().default(true),
  showSwipeHint: z.boolean().default(true),
  alignment: z.enum(["left", "center"]).default("left"),
  rtl: z.boolean().default(false),
  designSummary: z.string().max(240).optional(),
  userPrompt: z.string().max(600).optional(),
});
export type CarouselDesignSpec = z.infer<typeof CarouselDesignSpecSchema>;

export const CAROUSEL_DESIGN_PRESETS: readonly CarouselDesignSpec[] = [
  {
    presetId: "obsidian_blue",
    theme: "minimal_dark",
    layoutStyle: "classic_card",
    visualMotif: "orb_glow",
    palette: { background: "#09090B", surface: "#141418", ink: "#FAFAFA", accent: "#0066FF", secondaryAccent: "#3B82F6" },
    showIcons: true,
    slideIcons: ["bolt", "warning", "bulb", "chart", "check", "rocket"],
    showSlideNumber: true,
    showProgressBar: true,
    showSwipeHint: true,
    alignment: "left",
    rtl: false,
    designSummary: "Obsidian Blue",
  },
  {
    presetId: "editorial_cream",
    theme: "editorial_cream",
    layoutStyle: "split_header",
    visualMotif: "dots",
    palette: { background: "#F5F0E6", surface: "#FFFDF8", ink: "#171717", accent: "#B45309", secondaryAccent: "#1E293B" },
    showIcons: true,
    slideIcons: ["sparkles", "target", "layers", "bulb", "star", "arrow_up"],
    showSlideNumber: true,
    showProgressBar: true,
    showSwipeHint: true,
    alignment: "left",
    rtl: false,
    designSummary: "Editorial Cream",
  },
  {
    presetId: "clean_studio_orange",
    theme: "grid_clean",
    layoutStyle: "sidebar_stripe",
    visualMotif: "paper_grain",
    palette: { background: "#FAFAFA", surface: "#FFFFFF", ink: "#111827", accent: "#EA580C", secondaryAccent: "#F97316" },
    showIcons: true,
    slideIcons: ["flame", "bulb", "chart", "layers", "check", "rocket"],
    showSlideNumber: true,
    showProgressBar: true,
    showSwipeHint: true,
    alignment: "left",
    rtl: false,
    designSummary: "White & Orange Studio",
  },
  {
    presetId: "clean_light",
    theme: "grid_clean",
    layoutStyle: "big_number",
    visualMotif: "grid",
    palette: { background: "#F8FAFC", surface: "#FFFFFF", ink: "#0F172A", accent: "#2563EB", secondaryAccent: "#64748B" },
    showIcons: true,
    slideIcons: ["chart", "clock", "layers", "target", "check", "rocket"],
    showSlideNumber: true,
    showProgressBar: true,
    showSwipeHint: true,
    alignment: "left",
    rtl: false,
    designSummary: "Clean Studio Grid",
  },
  {
    presetId: "bold_sunset",
    theme: "bold_contrast",
    layoutStyle: "full_bleed",
    visualMotif: "corner_rings",
    palette: { background: "#111827", surface: "#1F2937", ink: "#F9FAFB", accent: "#F97316", secondaryAccent: "#FBBF24" },
    showIcons: true,
    slideIcons: ["flame", "warning", "bolt", "arrow_up", "shield", "rocket"],
    showSlideNumber: true,
    showProgressBar: true,
    showSwipeHint: true,
    alignment: "left",
    rtl: false,
    designSummary: "Bold Sunset",
  },
  {
    presetId: "slate_magazine",
    theme: "magazine_split",
    layoutStyle: "quote_focus",
    visualMotif: "diagonal_lines",
    palette: { background: "#0F172A", surface: "#1E293B", ink: "#F8FAFC", accent: "#38BDF8", secondaryAccent: "#818CF8" },
    showIcons: true,
    slideIcons: ["brain", "sparkles", "code", "layers", "star", "check"],
    showSlideNumber: true,
    showProgressBar: false,
    showSwipeHint: true,
    alignment: "center",
    rtl: false,
    designSummary: "Slate Magazine",
  },
  {
    presetId: "emerald_minimal",
    theme: "minimal_dark",
    layoutStyle: "classic_card",
    visualMotif: "stat_ring",
    palette: { background: "#090D0B", surface: "#111916", ink: "#F4FBF7", accent: "#10B981", secondaryAccent: "#34D399" },
    showIcons: true,
    slideIcons: ["dollar", "chart", "target", "shield", "check", "arrow_up"],
    showSlideNumber: true,
    showProgressBar: true,
    showSwipeHint: true,
    alignment: "left",
    rtl: false,
    designSummary: "Emerald Dark",
  },
  {
    presetId: "swiss_bold",
    theme: "grid_clean",
    layoutStyle: "swiss_editorial",
    visualMotif: "grid",
    palette: { background: "#FFFFFF", surface: "#F4F4F5", ink: "#09090B", accent: "#DC2626", secondaryAccent: "#18181B" },
    showIcons: false,
    slideIcons: ["bolt", "chart", "target", "layers", "check", "arrow_up"],
    showSlideNumber: true,
    showProgressBar: false,
    showSwipeHint: true,
    alignment: "left",
    rtl: false,
    designSummary: "Swiss Editorial",
  },
  {
    presetId: "creator_browser",
    theme: "grid_clean",
    layoutStyle: "browser_frame",
    visualMotif: "dots",
    palette: { background: "#EEF2FF", surface: "#FFFFFF", ink: "#1E1B4B", accent: "#4F46E5", secondaryAccent: "#6366F1" },
    showIcons: true,
    slideIcons: ["code", "layers", "bulb", "sparkles", "check", "rocket"],
    showSlideNumber: true,
    showProgressBar: true,
    showSwipeHint: true,
    alignment: "left",
    rtl: false,
    designSummary: "Creator Window",
  },
  {
    presetId: "midnight_neon",
    theme: "gradient_modern",
    layoutStyle: "minimal_pill",
    visualMotif: "mesh_gradient",
    palette: { background: "#060814", surface: "#0E132B", ink: "#F8FAFC", accent: "#06B6D4", secondaryAccent: "#3B82F6" },
    showIcons: true,
    slideIcons: ["bolt", "sparkles", "brain", "chart", "star", "rocket"],
    showSlideNumber: true,
    showProgressBar: true,
    showSwipeHint: true,
    alignment: "left",
    rtl: false,
    designSummary: "Midnight Cyber",
  },
  {
    presetId: "executive_gold",
    theme: "minimal_dark",
    layoutStyle: "quote_focus",
    visualMotif: "corner_rings",
    palette: { background: "#12100E", surface: "#1C1917", ink: "#FAF7F2", accent: "#D97706", secondaryAccent: "#F59E0B" },
    showIcons: true,
    slideIcons: ["star", "shield", "dollar", "target", "check", "arrow_up"],
    showSlideNumber: true,
    showProgressBar: false,
    showSwipeHint: true,
    alignment: "center",
    rtl: false,
    designSummary: "Executive Gold",
  },
  {
    presetId: "minimal_sand",
    theme: "editorial_cream",
    layoutStyle: "minimal_pill",
    visualMotif: "paper_grain",
    palette: { background: "#EFE9DF", surface: "#FBF8F3", ink: "#292524", accent: "#78350F", secondaryAccent: "#A16207" },
    showIcons: false,
    slideIcons: ["bulb", "layers", "target", "star", "check", "arrow_up"],
    showSlideNumber: true,
    showProgressBar: false,
    showSwipeHint: true,
    alignment: "left",
    rtl: false,
    designSummary: "Minimal Sand",
  },
  {
    presetId: "mono_stark",
    theme: "bold_contrast",
    layoutStyle: "swiss_editorial",
    visualMotif: "none",
    palette: { background: "#000000", surface: "#0A0A0A", ink: "#FFFFFF", accent: "#E4E4E7", secondaryAccent: "#A1A1AA" },
    showIcons: false,
    slideIcons: ["bolt", "warning", "bulb", "chart", "check", "rocket"],
    showSlideNumber: true,
    showProgressBar: true,
    showSwipeHint: true,
    alignment: "left",
    rtl: false,
    designSummary: "Stark Monochrome",
  },
  {
    presetId: "pastel_lavender",
    theme: "editorial_cream",
    layoutStyle: "comparison_box",
    visualMotif: "dots",
    palette: { background: "#F5F3FF", surface: "#FFFFFF", ink: "#1E1B4B", accent: "#7C3AED", secondaryAccent: "#A855F7" },
    showIcons: true,
    slideIcons: ["sparkles", "brain", "bulb", "chart", "star", "check"],
    showSlideNumber: true,
    showProgressBar: true,
    showSwipeHint: true,
    alignment: "left",
    rtl: false,
    designSummary: "Soft Lavender",
  },
  {
    presetId: "amber_terminal",
    theme: "minimal_dark",
    layoutStyle: "browser_frame",
    visualMotif: "grid",
    palette: { background: "#0A0A0C", surface: "#111216", ink: "#F4F4F5", accent: "#F59E0B", secondaryAccent: "#10B981" },
    showIcons: true,
    slideIcons: ["code", "bolt", "warning", "layers", "check", "rocket"],
    showSlideNumber: true,
    showProgressBar: true,
    showSwipeHint: true,
    alignment: "left",
    rtl: false,
    designSummary: "Dev Terminal",
  },
  {
    presetId: "coral_punch",
    theme: "bold_contrast",
    layoutStyle: "comparison_box",
    visualMotif: "diagonal_lines",
    palette: { background: "#FFF1F2", surface: "#FFFFFF", ink: "#1F1215", accent: "#E11D48", secondaryAccent: "#FB7185" },
    showIcons: true,
    slideIcons: ["flame", "warning", "bolt", "target", "check", "rocket"],
    showSlideNumber: true,
    showProgressBar: true,
    showSwipeHint: true,
    alignment: "left",
    rtl: false,
    designSummary: "Coral Punch",
  },
  {
    presetId: "royal_cobalt",
    theme: "bold_contrast",
    layoutStyle: "full_bleed",
    visualMotif: "stat_ring",
    palette: { background: "#0F1E46", surface: "#172A5E", ink: "#FFFFFF", accent: "#60A5FA", secondaryAccent: "#93C5FD" },
    showIcons: true,
    slideIcons: ["arrow_up", "chart", "target", "shield", "star", "rocket"],
    showSlideNumber: true,
    showProgressBar: true,
    showSwipeHint: true,
    alignment: "left",
    rtl: false,
    designSummary: "Royal Cobalt",
  },
  {
    presetId: "sage_journal",
    theme: "editorial_cream",
    layoutStyle: "split_header",
    visualMotif: "paper_grain",
    palette: { background: "#ECFDF5", surface: "#FFFFFF", ink: "#064E3B", accent: "#059669", secondaryAccent: "#10B981" },
    showIcons: true,
    slideIcons: ["bulb", "target", "clock", "layers", "check", "arrow_up"],
    showSlideNumber: true,
    showProgressBar: true,
    showSwipeHint: true,
    alignment: "left",
    rtl: false,
    designSummary: "Sage Journal",
  },
  {
    presetId: "magazine_crimson",
    theme: "magazine_split",
    layoutStyle: "big_number",
    visualMotif: "diagonal_lines",
    palette: { background: "#FAF9F6", surface: "#FFFFFF", ink: "#111827", accent: "#B91C1C", secondaryAccent: "#111827" },
    showIcons: false,
    slideIcons: ["flame", "chart", "target", "star", "check", "rocket"],
    showSlideNumber: true,
    showProgressBar: true,
    showSwipeHint: true,
    alignment: "left",
    rtl: false,
    designSummary: "Magazine Issue",
  },
  {
    presetId: "aurora_violet",
    theme: "gradient_modern",
    layoutStyle: "sidebar_stripe",
    visualMotif: "mesh_gradient",
    palette: { background: "#0D0914", surface: "#171123", ink: "#FAF5FF", accent: "#A855F7", secondaryAccent: "#EC4899" },
    showIcons: true,
    slideIcons: ["sparkles", "brain", "bolt", "chart", "star", "rocket"],
    showSlideNumber: true,
    showProgressBar: true,
    showSwipeHint: true,
    alignment: "left",
    rtl: false,
    designSummary: "Aurora Violet",
  },
];

function relLuminance(hex: string): number {
  const h = hex.replace("#", "");
  const r = parseInt(h.slice(0, 2), 16) / 255;
  const g = parseInt(h.slice(2, 4), 16) / 255;
  const b = parseInt(h.slice(4, 6), 16) / 255;
  const lin = (c: number) => (c <= 0.03928 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4));
  return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b);
}

/** WCAG 2.1 contrast ratio between two #RRGGBB colors. */
export function contrastRatioHex(a: string, b: string): number {
  const la = relLuminance(a);
  const lb = relLuminance(b);
  return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05);
}

/** Guarantees >= 4.5:1 ink contrast on both `background` and `surface`. */
export function ensureReadableCarouselPalette(palette: CarouselDesignPalette): CarouselDesignPalette {
  const bg = /^#[0-9A-Fa-f]{6}$/.test(palette.background) ? palette.background.toUpperCase() : "#09090B";
  const surface = /^#[0-9A-Fa-f]{6}$/.test(palette.surface) ? palette.surface.toUpperCase() : "#141418";
  const accent = /^#[0-9A-Fa-f]{6}$/.test(palette.accent) ? palette.accent.toUpperCase() : "#0066FF";
  let ink = /^#[0-9A-Fa-f]{6}$/.test(palette.ink) ? palette.ink.toUpperCase() : "#FAFAFA";

  if (contrastRatioHex(surface, ink) < 4.5 || contrastRatioHex(bg, ink) < 4.5) {
    const darkInk = "#0F172A";
    const lightInk = "#FAFAFA";
    const darkScore = Math.min(contrastRatioHex(surface, darkInk), contrastRatioHex(bg, darkInk));
    const lightScore = Math.min(contrastRatioHex(surface, lightInk), contrastRatioHex(bg, lightInk));
    ink = lightScore >= darkScore ? lightInk : darkInk;
  }

  return {
    background: bg,
    surface,
    ink,
    accent,
    ...(palette.secondaryAccent && /^#[0-9A-Fa-f]{6}$/.test(palette.secondaryAccent)
      ? { secondaryAccent: palette.secondaryAccent.toUpperCase() }
      : {}),
  };
}

export const CarouselDesignRequestSchema = z.object({
  prompt: z.string().max(600).default(""),
  slides: z
    .array(
      z.object({
        index: z.number().int().min(1),
        role: z.string().max(40).default("value"),
        headline: z.string().max(180).default(""),
        body: z.string().max(500).default(""),
      })
    )
    .max(12)
    .default([]),
  creatorName: z.string().max(60).optional(),
  creatorHandle: z.string().max(48).optional(),
  brandAccentHex: HexColorSchema.optional(),
  brandSecondaryHex: HexColorSchema.optional(),
  useBrandIdentity: z.boolean().optional(),
  templateSelected: z.boolean().optional(),
  rtl: z.boolean().optional(),
});
export type CarouselDesignRequest = z.infer<typeof CarouselDesignRequestSchema>;

const NAMED_PROMPT_COLOR_PATTERNS: Array<{ pattern: RegExp; hex: string }> = [
  { pattern: /\b(crimson|rose|ruby)\b|\bred\b/i, hex: "#E11D48" },
  { pattern: /\b(purple|violet|lavender|lilac)\b/i, hex: "#7C3AED" },
  { pattern: /\b(pink|magenta|fuchsia)\b/i, hex: "#EC4899" },
  { pattern: /\b(gold|amber|yellow|mustard)\b/i, hex: "#D97706" },
  { pattern: /\b(cyan|teal|aqua|turquoise)\b/i, hex: "#0891B2" },
  { pattern: /\b(blue|cobalt|indigo|navy|sapphire)\b/i, hex: "#2563EB" },
  { pattern: /\b(orange|coral|terracotta|tangerine)\b/i, hex: "#F97316" },
  { pattern: /\b(green|emerald|mint|sage|lime)\b/i, hex: "#10B981" },
];

const NON_BRAND_THEME_KEYWORDS =
  /\b(cream|beige|ivory|monochrome|black\s+and\s+white|b&w|noir|obsidian|charcoal|pastel|neon|sunset|midnight|studio\s+orange)\b/i;

export interface PromptColorDetection {
  hasExplicitColors: boolean;
  hexes: string[];
  accentHex: string | null;
  secondaryHex: string | null;
}

/**
 * Extracts explicit hex codes or color keywords requested inside a user's prompt.
 * Used across both AI Carousel Designer and Carousel Worker to decide when prompt colors override Brand Identity.
 */
export function detectCarouselPromptColors(prompt: string | null | undefined): PromptColorDetection {
  const raw = String(prompt || "");
  const hexes: string[] = [];
  for (const m of raw.matchAll(/#[0-9A-Fa-f]{6}\b/g)) {
    const up = m[0].toUpperCase();
    if (!hexes.includes(up)) hexes.push(up);
  }
  const namedHits: string[] = [];
  for (const entry of NAMED_PROMPT_COLOR_PATTERNS) {
    if (entry.pattern.test(raw) && !namedHits.includes(entry.hex)) {
      namedHits.push(entry.hex);
    }
  }
  const merged = [...hexes, ...namedHits.filter((h) => !hexes.includes(h))];
  const hasThemeOverride = NON_BRAND_THEME_KEYWORDS.test(raw);
  return {
    hasExplicitColors: merged.length > 0 || hasThemeOverride,
    hexes: merged,
    accentHex: merged[0] ?? null,
    secondaryHex: merged[1] ?? null,
  };
}

export interface CarouselBrandPolicy {
  colorSource: "template" | "prompt" | "brand" | "neutral";
  applyBrandColors: boolean;
  applyBrandLanguage: boolean;
  accentHex: string | null;
  secondaryHex: string | null;
  explicitPromptColors: string[];
}

/**
 * Canonical precedence rule for Carousel generation:
 * 1) Explicit template selected -> use template colors (ignore Brand Identity colors).
 * 2) Prompt explicitly names colors -> prioritize prompt colors.
 * 3) Brand Identity enabled (default ON) -> use Brand Identity colors & language.
 * 4) Disabled / neutral -> let defaults apply without forcing Brand Identity.
 */
export function resolveCarouselBrandPolicy(params: {
  templateSelected?: boolean;
  useBrandIdentity?: boolean;
  prompt?: string | null;
  brandPrimaryHex?: string | null;
  brandSecondaryHex?: string | null;
}): CarouselBrandPolicy {
  const useBrand = params.useBrandIdentity !== false;
  const promptColors = detectCarouselPromptColors(params.prompt);
  const normHex = (v: string | null | undefined) => {
    const s = String(v || "").trim().toUpperCase();
    return /^#[0-9A-F]{6}$/.test(s) ? s : null;
  };
  const brandPrimary = normHex(params.brandPrimaryHex);
  const brandSecondary = normHex(params.brandSecondaryHex);

  if (params.templateSelected) {
    return {
      colorSource: "template",
      applyBrandColors: false,
      applyBrandLanguage: useBrand,
      accentHex: null,
      secondaryHex: null,
      explicitPromptColors: promptColors.hexes,
    };
  }

  if (promptColors.hasExplicitColors) {
    return {
      colorSource: "prompt",
      applyBrandColors: false,
      applyBrandLanguage: useBrand,
      accentHex: promptColors.accentHex,
      secondaryHex: promptColors.secondaryHex,
      explicitPromptColors: promptColors.hexes,
    };
  }

  if (useBrand && (brandPrimary || brandSecondary)) {
    return {
      colorSource: "brand",
      applyBrandColors: true,
      applyBrandLanguage: true,
      accentHex: brandPrimary ?? brandSecondary,
      secondaryHex: brandSecondary && brandSecondary !== brandPrimary ? brandSecondary : null,
      explicitPromptColors: [],
    };
  }

  return {
    colorSource: "neutral",
    applyBrandColors: false,
    applyBrandLanguage: useBrand,
    accentHex: null,
    secondaryHex: null,
    explicitPromptColors: [],
  };
}
