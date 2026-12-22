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
] as const;
export type CarouselVisualMotif = (typeof CAROUSEL_VISUAL_MOTIFS)[number];

export const CAROUSEL_LAYOUT_STYLES = [
  "classic_card",
  "full_bleed",
  "split_header",
  "quote_focus",
  "big_number",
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
    designSummary: "Obsidian dark card with crisp electric blue accents and subtle glow.",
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
    designSummary: "Warm editorial cream canvas with refined amber-bronze highlights and dot grid.",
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
    designSummary: "Bright clean studio grid with oversized slide numbers and sharp blue accents.",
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
    designSummary: "High-impact slate canvas with warm sunset coral accents and corner rings.",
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
    designSummary: "Centered magazine editorial slate with sky-blue accent and diagonal texture.",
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
    designSummary: "Clean deep charcoal with balanced emerald highlights and stat rings.",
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
  rtl: z.boolean().optional(),
});
export type CarouselDesignRequest = z.infer<typeof CarouselDesignRequestSchema>;
