import { z } from "zod";
import type { Scene2D, Easing2D, Backdrop2D } from "./scene2d.schema";

export const PRO_TEMPLATE_CATEGORIES = [
  "Minimal",
  "Editorial",
  "Data & Tech",
  "Creator",
] as const;

export type ProTemplateCategory = (typeof PRO_TEMPLATE_CATEGORIES)[number];

export interface ProTemplate2D {
  id: string;
  name: string;
  category: ProTemplateCategory;
  subtitle: string;
  bg: string;
  surface: string;
  surfaceBorder: string;
  ink: string;
  inkMuted: string;
  accent: string;
  accentContrast: string;
  captionPillBg: string;
  captionText: string;
  fontDisplay: string;
  fontBody: string;
  fontMono: string;
  cardRadiusPx: number;
  borderWidthPx: number;
  backdropMode: Backdrop2D["mode"];
  defaultEasing: Easing2D;
  bgmMood: string;
  bgmBpm: number;
  sfxProfile: "subtle" | "crisp" | "warm";
  promptDirectives: string;
}

export const ProTemplateIdSchema = z.enum([
  "obsidian_minimal",
  "warm_cream_editorial",
  "swiss_mono_print",
  "notion_linen",
  "apple_keynote_clean",
  "stripe_slate_precision",
  "ivory_explainer_pro",
  "nordic_frosted_glass",
  "midnight_monograph",
  "bold_contrast_pro",
  "architect_blueprint",
  "financier_wsj_serif",
  "saas_demo_split",
  "podcast_waveform_mono",
  "docu_chapter_noir",
  "clean_clinical_lab",
  "luxury_champagne_edit",
  "founder_memo_notes",
  "split_comparison_pro",
  "kinetic_diagram_flow",
]);

export type ProTemplateId = z.infer<typeof ProTemplateIdSchema>;

export const PRO_2D_TEMPLATES: readonly ProTemplate2D[] = [
  {
    id: "obsidian_minimal",
    name: "Obsidian Minimal",
    category: "Minimal",
    subtitle: "Pure black canvas, 1px zinc rules, crisp Linear-style type",
    bg: "#09090B",
    surface: "#121215",
    surfaceBorder: "#27272A",
    ink: "#FAFAFA",
    inkMuted: "#A1A1AA",
    accent: "#3B82F6",
    accentContrast: "#FFFFFF",
    captionPillBg: "#2563EB",
    captionText: "#FFFFFF",
    fontDisplay: "Inter",
    fontBody: "Inter",
    fontMono: "JetBrains Mono",
    cardRadiusPx: 18,
    borderWidthPx: 1.5,
    backdropMode: "dotGrid",
    defaultEasing: "easeOutCubic",
    bgmMood: "minimal_pulse",
    bgmBpm: 96,
    sfxProfile: "subtle",
    promptDirectives: "Monochrome dark precision, wide margins, 1px borders, zero extra decoration.",
  },
  {
    id: "warm_cream_editorial",
    name: "Warm Cream Editorial",
    category: "Editorial",
    subtitle: "Cream paper, terracotta highlights & forest-teal active word pills",
    bg: "#FBF7F2",
    surface: "#FFFFFF",
    surfaceBorder: "#E7DDD1",
    ink: "#1C1917",
    inkMuted: "#6B6259",
    accent: "#E86A33",
    accentContrast: "#FFFFFF",
    captionPillBg: "#176B53",
    captionText: "#FFFFFF",
    fontDisplay: "Inter",
    fontBody: "Inter",
    fontMono: "JetBrains Mono",
    cardRadiusPx: 24,
    borderWidthPx: 1.5,
    backdropMode: "radialGlow",
    defaultEasing: "easeOutBack",
    bgmMood: "lofi_rhodes",
    bgmBpm: 102,
    sfxProfile: "warm",
    promptDirectives: "Warm paper studio tone, frosted cream cards, curved SVG wave dividers, teal caption pills.",
  },
  {
    id: "swiss_mono_print",
    name: "Swiss Mono Print",
    category: "Editorial",
    subtitle: "Brutalist 0px grid, carbon ink & single aviation-red index",
    bg: "#F5F4F0",
    surface: "#ECEAE4",
    surfaceBorder: "#141414",
    ink: "#141414",
    inkMuted: "#57534E",
    accent: "#DC2626",
    accentContrast: "#FFFFFF",
    captionPillBg: "#141414",
    captionText: "#FFFFFF",
    fontDisplay: "Archivo Black",
    fontBody: "Inter",
    fontMono: "JetBrains Mono",
    cardRadiusPx: 0,
    borderWidthPx: 2,
    backdropMode: "lineGrid",
    defaultEasing: "easeOutCubic",
    bgmMood: "minimal_pulse",
    bgmBpm: 104,
    sfxProfile: "crisp",
    promptDirectives: "Sharp 0px corners, uppercase bracketed kickers [01], high-contrast Swiss typography.",
  },
  {
    id: "notion_linen",
    name: "Notion Linen",
    category: "Minimal",
    subtitle: "Warm off-white canvas, hairline strokes & serif headlines",
    bg: "#FAF9F6",
    surface: "#FFFFFF",
    surfaceBorder: "#E5E5E0",
    ink: "#18181B",
    inkMuted: "#71717A",
    accent: "#18181B",
    accentContrast: "#FFFFFF",
    captionPillBg: "#18181B",
    captionText: "#FFFFFF",
    fontDisplay: "Instrument Serif",
    fontBody: "Inter",
    fontMono: "JetBrains Mono",
    cardRadiusPx: 14,
    borderWidthPx: 1,
    backdropMode: "solid",
    defaultEasing: "easeOutCubic",
    bgmMood: "lofi_rhodes",
    bgmBpm: 92,
    sfxProfile: "subtle",
    promptDirectives: "Editorial document aesthetic, warm off-white space, clean step chips and crisp bullets.",
  },
  {
    id: "apple_keynote_clean",
    name: "Keynote Studio",
    category: "Minimal",
    subtitle: "Clean studio white, graphite headlines & focal hierarchy",
    bg: "#F5F5F7",
    surface: "#FFFFFF",
    surfaceBorder: "#D2D2D7",
    ink: "#1D1D1F",
    inkMuted: "#6E6E73",
    accent: "#0071E3",
    accentContrast: "#FFFFFF",
    captionPillBg: "#1D1D1F",
    captionText: "#FFFFFF",
    fontDisplay: "Inter",
    fontBody: "Inter",
    fontMono: "JetBrains Mono",
    cardRadiusPx: 26,
    borderWidthPx: 1,
    backdropMode: "linearGradient",
    defaultEasing: "spring",
    bgmMood: "ambient_pulse",
    bgmBpm: 98,
    sfxProfile: "subtle",
    promptDirectives: "Spacious single-metric stage, smooth spring scale reveals, unmistakable headline contrast.",
  },
  {
    id: "stripe_slate_precision",
    name: "Stripe Slate",
    category: "Data & Tech",
    subtitle: "Deep nautical slate, clean isometric rules & crisp charts",
    bg: "#0A2540",
    surface: "#112F4E",
    surfaceBorder: "#23486E",
    ink: "#FFFFFF",
    inkMuted: "#ADBDCC",
    accent: "#635BFF",
    accentContrast: "#FFFFFF",
    captionPillBg: "#635BFF",
    captionText: "#FFFFFF",
    fontDisplay: "Inter",
    fontBody: "Inter",
    fontMono: "JetBrains Mono",
    cardRadiusPx: 16,
    borderWidthPx: 1.5,
    backdropMode: "lineGrid",
    defaultEasing: "easeOutCubic",
    bgmMood: "minimal_pulse",
    bgmBpm: 100,
    sfxProfile: "crisp",
    promptDirectives: "Fintech clarity, animated line/bar charts, subtle translucent gridlines and clean numeric counters.",
  },
  {
    id: "ivory_explainer_pro",
    name: "Ivory Explainer",
    category: "Editorial",
    subtitle: "Sand editorial paper, highlight underline bars & map diagrams",
    bg: "#F4EFE6",
    surface: "#FFFDF9",
    surfaceBorder: "#DCD3C4",
    ink: "#1C1917",
    inkMuted: "#57534E",
    accent: "#D97706",
    accentContrast: "#FFFFFF",
    captionPillBg: "#B45309",
    captionText: "#FFFFFF",
    fontDisplay: "Inter",
    fontBody: "Inter",
    fontMono: "JetBrains Mono",
    cardRadiusPx: 12,
    borderWidthPx: 1.5,
    backdropMode: "dotGrid",
    defaultEasing: "easeOutCubic",
    bgmMood: "lofi_rhodes",
    bgmBpm: 98,
    sfxProfile: "warm",
    promptDirectives: "Journalistic storytelling, thick highlight bars, clear numbered evidence callouts.",
  },
  {
    id: "nordic_frosted_glass",
    name: "Nordic Glass",
    category: "Minimal",
    subtitle: "Cool mist palette, crisp white translucent tiles & glacier teal",
    bg: "#F1F5F9",
    surface: "#FFFFFF",
    surfaceBorder: "#CBD5E1",
    ink: "#0F172A",
    inkMuted: "#475569",
    accent: "#0F766E",
    accentContrast: "#FFFFFF",
    captionPillBg: "#0F766E",
    captionText: "#FFFFFF",
    fontDisplay: "Plus Jakarta Sans",
    fontBody: "Inter",
    fontMono: "JetBrains Mono",
    cardRadiusPx: 22,
    borderWidthPx: 1.5,
    backdropMode: "radialGlow",
    defaultEasing: "spring",
    bgmMood: "ambient_pulse",
    bgmBpm: 94,
    sfxProfile: "subtle",
    promptDirectives: "Calm frosted cards with rounded geometry, uncluttered breathing room, teal progress rings.",
  },
  {
    id: "midnight_monograph",
    name: "Midnight Monograph",
    category: "Data & Tech",
    subtitle: "Obsidian slate ink, silver metadata & geometric metric cards",
    bg: "#0B0F17",
    surface: "#131A26",
    surfaceBorder: "#232E42",
    ink: "#F8FAFC",
    inkMuted: "#94A3B8",
    accent: "#38BDF8",
    accentContrast: "#090D16",
    captionPillBg: "#0284C7",
    captionText: "#FFFFFF",
    fontDisplay: "Inter",
    fontBody: "Inter",
    fontMono: "JetBrains Mono",
    cardRadiusPx: 16,
    borderWidthPx: 1,
    backdropMode: "linearGradient",
    defaultEasing: "easeOutCubic",
    bgmMood: "minimal_pulse",
    bgmBpm: 100,
    sfxProfile: "crisp",
    promptDirectives: "High-precision dark monograph, crisp cyan trend arcs and structured step cards.",
  },
  {
    id: "bold_contrast_pro",
    name: "Bold Contrast Pro",
    category: "Creator",
    subtitle: "Matte black studio contrast with one restrained amber accent",
    bg: "#111111",
    surface: "#1C1C1E",
    surfaceBorder: "#2C2C2E",
    ink: "#FFFFFF",
    inkMuted: "#A1A1AA",
    accent: "#F59E0B",
    accentContrast: "#111111",
    captionPillBg: "#F59E0B",
    captionText: "#111111",
    fontDisplay: "Archivo Black",
    fontBody: "Inter",
    fontMono: "JetBrains Mono",
    cardRadiusPx: 20,
    borderWidthPx: 2,
    backdropMode: "solid",
    defaultEasing: "easeOutBack",
    bgmMood: "minimal_pulse",
    bgmBpm: 108,
    sfxProfile: "crisp",
    promptDirectives: "High-retention creator typography, giant clean counters, single amber power emphasis.",
  },
  {
    id: "architect_blueprint",
    name: "Architect Blueprint",
    category: "Data & Tech",
    subtitle: "Technical navy grid, vector diagrams & animated connectors",
    bg: "#0F172A",
    surface: "#16213A",
    surfaceBorder: "#334155",
    ink: "#F1F5F9",
    inkMuted: "#94A3B8",
    accent: "#60A5FA",
    accentContrast: "#0F172A",
    captionPillBg: "#2563EB",
    captionText: "#FFFFFF",
    fontDisplay: "JetBrains Mono",
    fontBody: "Inter",
    fontMono: "JetBrains Mono",
    cardRadiusPx: 8,
    borderWidthPx: 1.5,
    backdropMode: "lineGrid",
    defaultEasing: "easeOutCubic",
    bgmMood: "ambient_pulse",
    bgmBpm: 96,
    sfxProfile: "crisp",
    promptDirectives: "Engineering schematic nodes, orthogonal arrows, technical mono tags and system flowcharts.",
  },
  {
    id: "financier_wsj_serif",
    name: "Financier Newsprint",
    category: "Editorial",
    subtitle: "Refined warm newsprint, deep charcoal & forest-green trend lines",
    bg: "#F9F8F4",
    surface: "#FFFFFF",
    surfaceBorder: "#D6D3CD",
    ink: "#1F2937",
    inkMuted: "#6B7280",
    accent: "#15803D",
    accentContrast: "#FFFFFF",
    captionPillBg: "#15803D",
    captionText: "#FFFFFF",
    fontDisplay: "Instrument Serif",
    fontBody: "Inter",
    fontMono: "JetBrains Mono",
    cardRadiusPx: 10,
    borderWidthPx: 1,
    backdropMode: "solid",
    defaultEasing: "easeOutCubic",
    bgmMood: "lofi_rhodes",
    bgmBpm: 90,
    sfxProfile: "subtle",
    promptDirectives: "Executive financial publication look, horizontal thin rules, clean area/line performance plots.",
  },
  {
    id: "saas_demo_split",
    name: "SaaS Demo Split",
    category: "Data & Tech",
    subtitle: "Crisp top UI workspace card split cleanly over lower framing",
    bg: "#FFFFFF",
    surface: "#F8FAFC",
    surfaceBorder: "#E2E8F0",
    ink: "#0F172A",
    inkMuted: "#64748B",
    accent: "#2563EB",
    accentContrast: "#FFFFFF",
    captionPillBg: "#2563EB",
    captionText: "#FFFFFF",
    fontDisplay: "Plus Jakarta Sans",
    fontBody: "Inter",
    fontMono: "JetBrains Mono",
    cardRadiusPx: 20,
    borderWidthPx: 1.5,
    backdropMode: "dotGrid",
    defaultEasing: "spring",
    bgmMood: "ambient_pulse",
    bgmBpm: 102,
    sfxProfile: "crisp",
    promptDirectives: "Product demo split panels, interactive checklists, crisp browser/app window framing.",
  },
  {
    id: "podcast_waveform_mono",
    name: "Podcast Mono",
    category: "Creator",
    subtitle: "Charcoal studio stage, kinetic audio bars & minimal quotes",
    bg: "#141416",
    surface: "#1E1E22",
    surfaceBorder: "#2E2E34",
    ink: "#FAFAFA",
    inkMuted: "#A1A1AA",
    accent: "#E4E4E7",
    accentContrast: "#141416",
    captionPillBg: "#FAFAFA",
    captionText: "#141416",
    fontDisplay: "Inter",
    fontBody: "Inter",
    fontMono: "JetBrains Mono",
    cardRadiusPx: 20,
    borderWidthPx: 1,
    backdropMode: "radialGlow",
    defaultEasing: "easeOutCubic",
    bgmMood: "lofi_rhodes",
    bgmBpm: 92,
    sfxProfile: "subtle",
    promptDirectives: "Voice-first stage with animated symmetric waveform bars, quote typography, calm pacing.",
  },
  {
    id: "docu_chapter_noir",
    name: "Docu Chapter Noir",
    category: "Editorial",
    subtitle: "Cinematic obsidian, thin chapter rules & understated scale",
    bg: "#0D0D0F",
    surface: "#16161A",
    surfaceBorder: "#27272E",
    ink: "#F4F4F5",
    inkMuted: "#9F9FA9",
    accent: "#D4D4D8",
    accentContrast: "#0D0D0F",
    captionPillBg: "#27272A",
    captionText: "#FAFAFA",
    fontDisplay: "Instrument Serif",
    fontBody: "Inter",
    fontMono: "JetBrains Mono",
    cardRadiusPx: 6,
    borderWidthPx: 1,
    backdropMode: "linearGradient",
    defaultEasing: "easeInOutCubic",
    bgmMood: "ambient_pulse",
    bgmBpm: 86,
    sfxProfile: "subtle",
    promptDirectives: "Documentary chapter title cards, hairline dividers, composed cinematic ease-in-out timing.",
  },
  {
    id: "clean_clinical_lab",
    name: "Clinical Lab",
    category: "Data & Tech",
    subtitle: "Sterile pure white canvas, icy tiles & single cyan accent",
    bg: "#FFFFFF",
    surface: "#F8FAFC",
    surfaceBorder: "#E2E8F0",
    ink: "#0F172A",
    inkMuted: "#64748B",
    accent: "#0284C7",
    accentContrast: "#FFFFFF",
    captionPillBg: "#0284C7",
    captionText: "#FFFFFF",
    fontDisplay: "Inter",
    fontBody: "Inter",
    fontMono: "JetBrains Mono",
    cardRadiusPx: 16,
    borderWidthPx: 1,
    backdropMode: "dotGrid",
    defaultEasing: "easeOutCubic",
    bgmMood: "ambient_pulse",
    bgmBpm: 96,
    sfxProfile: "subtle",
    promptDirectives: "Medical/science explainer clarity, clean gauge rings, step-by-step molecular/data diagrams.",
  },
  {
    id: "luxury_champagne_edit",
    name: "Champagne Studio",
    category: "Minimal",
    subtitle: "Deep espresso tone, warm stone type & fine champagne rules",
    bg: "#12100E",
    surface: "#1B1815",
    surfaceBorder: "#322C25",
    ink: "#F5F2ED",
    inkMuted: "#A89F94",
    accent: "#C8A96A",
    accentContrast: "#12100E",
    captionPillBg: "#C8A96A",
    captionText: "#12100E",
    fontDisplay: "Instrument Serif",
    fontBody: "Inter",
    fontMono: "JetBrains Mono",
    cardRadiusPx: 12,
    borderWidthPx: 1,
    backdropMode: "radialGlow",
    defaultEasing: "easeInOutCubic",
    bgmMood: "lofi_rhodes",
    bgmBpm: 88,
    sfxProfile: "warm",
    promptDirectives: "Refined editorial luxury, unhurried ease-in-out transitions, fine gold hairline frames.",
  },
  {
    id: "founder_memo_notes",
    name: "Founder Memo",
    category: "Creator",
    subtitle: "Off-white memo pad, graphite ink & clean marker highlights",
    bg: "#FCFBF7",
    surface: "#FFFFFF",
    surfaceBorder: "#E4E1D8",
    ink: "#27272A",
    inkMuted: "#71717A",
    accent: "#CA8A04",
    accentContrast: "#FFFFFF",
    captionPillBg: "#27272A",
    captionText: "#FFFFFF",
    fontDisplay: "Inter",
    fontBody: "Inter",
    fontMono: "JetBrains Mono",
    cardRadiusPx: 14,
    borderWidthPx: 1.5,
    backdropMode: "lineGrid",
    defaultEasing: "easeOutCubic",
    bgmMood: "lofi_rhodes",
    bgmBpm: 95,
    sfxProfile: "warm",
    promptDirectives: "Founder voice note aesthetic, clean checklist lines, underlined key insights.",
  },
  {
    id: "split_comparison_pro",
    name: "Split Comparison",
    category: "Creator",
    subtitle: "High-clarity Old vs New / A vs B contrasting card columns",
    bg: "#F4F4F5",
    surface: "#FFFFFF",
    surfaceBorder: "#D4D4D8",
    ink: "#18181B",
    inkMuted: "#52525B",
    accent: "#16A34A",
    accentContrast: "#FFFFFF",
    captionPillBg: "#18181B",
    captionText: "#FFFFFF",
    fontDisplay: "Inter",
    fontBody: "Inter",
    fontMono: "JetBrains Mono",
    cardRadiusPx: 18,
    borderWidthPx: 1.5,
    backdropMode: "solid",
    defaultEasing: "easeOutBack",
    bgmMood: "minimal_pulse",
    bgmBpm: 104,
    sfxProfile: "crisp",
    promptDirectives: "Side-by-side comparison cards, muted red/neutral vs emerald clarity, animated delta badges.",
  },
  {
    id: "kinetic_diagram_flow",
    name: "Kinetic Diagram",
    category: "Data & Tech",
    subtitle: "Graphite dark surface, animated flow arrows & process rings",
    bg: "#18181B",
    surface: "#222227",
    surfaceBorder: "#34343B",
    ink: "#FAFAFA",
    inkMuted: "#A1A1AA",
    accent: "#10B981",
    accentContrast: "#09090B",
    captionPillBg: "#10B981",
    captionText: "#09090B",
    fontDisplay: "Plus Jakarta Sans",
    fontBody: "Inter",
    fontMono: "JetBrains Mono",
    cardRadiusPx: 20,
    borderWidthPx: 1.5,
    backdropMode: "dotGrid",
    defaultEasing: "spring",
    bgmMood: "ambient_pulse",
    bgmBpm: 100,
    sfxProfile: "crisp",
    promptDirectives: "Multi-node process animation, sequential arrows, vector paths and step completion rings.",
  },
] as const;

export function getProTemplate2D(id?: string | null): ProTemplate2D {
  return PRO_2D_TEMPLATES.find((t) => t.id === id) ?? PRO_2D_TEMPLATES[0];
}

/**
 * Deterministically builds a rich, cinema-paced multi-scene showcase Scene2D plan
 * for any of the 20 Pro Templates — used for both Prompt-Only mode fallback/scaffolding
 * and full 20-template verification rendering.
 */
export function buildTemplateShowcaseScenes(params: {
  templateId: string;
  title: string;
  hook: string;
  metricValue?: string;
  metricLabel?: string;
  bullets?: string[];
  ctaText?: string;
  hasSpeakerVideo?: boolean;
  overlayZone?: "top" | "bottom";
  totalDurationMs?: number;
}): Scene2D[] {
  const tpl = getProTemplate2D(params.templateId);
  const total = Math.max(8000, params.totalDurationMs ?? 16000);
  const s1End = Math.round(total * (params.hasSpeakerVideo ? 0.22 : 0.24));
  const s2End = Math.round(total * 0.56);
  const outroDur = total >= 30000 ? 2400 : Math.min(4200, Math.round(total * 0.14));
  const s3End = params.hasSpeakerVideo ? total - outroDur : Math.round(total * 0.84);
  const overlayTop = (params.overlayZone ?? "top") === "top";
  const metricVal = params.metricValue ?? "3.4x";
  const metricLbl = params.metricLabel ?? "Retention Lift";
  const bullets = (params.bullets && params.bullets.length >= 3
    ? params.bullets
    : [
        "Hook frames establish instant visual stakes",
        "Structured 2D motion guides viewer attention",
        "Clean audio ducking + tactile SFX lock pacing",
      ]
  ).slice(0, 3);
  const cta = params.ctaText ?? "180 SOCIAL STUDIO";

  const splitVideoSlot = params.hasSpeakerVideo
    ? ({
        layout: "split_bottom" as const,
        splitRatio: 0.44,
        dividerColor: tpl.accent,
        dividerWave: true,
        borderRadiusPx: tpl.cardRadiusPx,
      })
    : undefined;

  const fullVideoSlot = params.hasSpeakerVideo
    ? ({ layout: "fullscreen" as const } as const)
    : undefined;

  // Custom crisp SVG spark arrow path (universal vector illustration showcase)
  const growthPath = "M 6 76 L 32 54 L 54 62 L 90 18 M 74 18 L 90 18 L 90 34";

  return [
    // Scene 1: Editorial Hook Card + Kinetic Progress Arc
    {
      id: `${tpl.id}_hook`,
      startMs: 0,
      endMs: s1End,
      templateId: tpl.id,
      role: "hook",
      backdrop: {
        mode: params.hasSpeakerVideo ? "transparent" : tpl.backdropMode,
        primaryColor: tpl.bg,
        secondaryColor: tpl.surface,
        accentColor: tpl.accent,
        glowX: 0.5,
        glowY: 0.28,
        glowRadius: 0.65,
        gridSpacingPx: 54,
        gridOpacity: 0.14,
      },
      videoSlot: fullVideoSlot,
      enter: { type: "fade", durationMs: 240 },
      nodes: [
        {
          id: "hook_badge",
          type: "pillBadge",
          x: 0.5,
          y: params.hasSpeakerVideo ? (overlayTop ? 0.12 : 0.51) : 0.27,
          width: 0.56,
          height: 0.048,
          scaleX: 1,
          scaleY: 1,
          rotationDeg: 0,
          opacity: 1,
          startMs: 80,
          enter: tpl.defaultEasing,
          enterDurationMs: 320,
          enterOffsetY: 0.025,
          fill: tpl.surface,
          stroke: tpl.accent,
          strokeWidthPx: tpl.borderWidthPx,
          radiusPx: tpl.cardRadiusPx > 0 ? 99 : 0,
          text: tpl.name.toUpperCase(),
          textColor: tpl.accent,
          fontFamily: tpl.fontMono,
          fontWeight: 700,
          fontSizePx: 26,
        },
        {
          id: "hook_title_card",
          type: "card",
          x: 0.5,
          y: params.hasSpeakerVideo ? (overlayTop ? 0.24 : 0.63) : 0.44,
          width: 0.86,
          height: params.hasSpeakerVideo ? 0.145 : 0.22,
          scaleX: 1,
          scaleY: 1,
          rotationDeg: 0,
          opacity: 1,
          startMs: 160,
          enter: tpl.defaultEasing,
          enterDurationMs: 380,
          enterOffsetY: 0.035,
          fill: tpl.surface,
          stroke: tpl.surfaceBorder,
          strokeWidthPx: tpl.borderWidthPx,
          radiusPx: tpl.cardRadiusPx,
          shadowBlurPx: 24,
          shadowColor: "rgba(0,0,0,0.18)",
        },
        {
          id: "hook_title_text",
          type: "text",
          x: 0.5,
          y: params.hasSpeakerVideo ? (overlayTop ? 0.24 : 0.63) : 0.44,
          width: 0.78,
          height: params.hasSpeakerVideo ? 0.12 : 0.19,
          scaleX: 1,
          scaleY: 1,
          rotationDeg: 0,
          opacity: 1,
          startMs: 220,
          enter: tpl.defaultEasing,
          enterDurationMs: 360,
          enterOffsetY: 0.02,
          text: params.hook,
          textColor: tpl.ink,
          fontFamily: tpl.fontDisplay,
          fontWeight: 800,
          fontSizePx: params.hasSpeakerVideo ? 42 : 58,
          align: "center",
        },
        ...(!params.hasSpeakerVideo
          ? [
              {
                id: "hook_arc",
                type: "arc" as const,
                x: 0.5,
                y: 0.67,
                width: 0.18,
                height: 0.18,
                scaleX: 1,
                scaleY: 1,
                rotationDeg: 0,
                opacity: 1,
                startMs: 320,
                enter: "spring" as const,
                enterDurationMs: 600,
                enterOffsetY: 0.02,
                stroke: tpl.accent,
                strokeWidthPx: 10,
                sweepAngleDeg: 280,
                drawProgress: 1,
              },
              {
                id: "hook_svg_spark",
                type: "svgPath" as const,
                x: 0.5,
                y: 0.67,
                width: 0.09,
                height: 0.09,
                scaleX: 1,
                scaleY: 1,
                rotationDeg: 0,
                opacity: 1,
                startMs: 420,
                enter: "easeOutCubic" as const,
                enterDurationMs: 500,
                enterOffsetY: 0,
                pathData: growthPath,
                stroke: tpl.ink,
                strokeWidthPx: 6,
                viewBoxWidth: 100,
                viewBoxHeight: 100,
              },
            ]
          : []),
      ],
    },

    // Scene 2: Split-Screen / Animated Data Chart + Metric Counter
    {
      id: `${tpl.id}_data`,
      startMs: s1End,
      endMs: s2End,
      templateId: tpl.id,
      role: params.hasSpeakerVideo ? "split_demo" : "data_chart",
      backdrop: {
        mode: tpl.backdropMode,
        primaryColor: tpl.bg,
        secondaryColor: tpl.surface,
        accentColor: tpl.accent,
        glowX: 0.25,
        glowY: 0.2,
        glowRadius: 0.55,
        gridSpacingPx: 48,
        gridOpacity: 0.12,
      },
      videoSlot: splitVideoSlot,
      enter: { type: "slide_up", durationMs: 320 },
      nodes: [
        {
          id: "data_card",
          type: "card",
          x: 0.5,
          y: params.hasSpeakerVideo ? 0.215 : 0.44,
          width: 0.88,
          height: params.hasSpeakerVideo ? 0.36 : 0.52,
          scaleX: 1,
          scaleY: 1,
          rotationDeg: 0,
          opacity: 1,
          startMs: 60,
          enter: tpl.defaultEasing,
          enterDurationMs: 360,
          enterOffsetY: 0.03,
          fill: tpl.surface,
          stroke: tpl.surfaceBorder,
          strokeWidthPx: tpl.borderWidthPx,
          radiusPx: tpl.cardRadiusPx,
          shadowBlurPx: 20,
          shadowColor: "rgba(0,0,0,0.14)",
        },
        {
          id: "data_metric_counter",
          type: "counter",
          x: 0.5,
          y: params.hasSpeakerVideo ? 0.12 : 0.27,
          width: 0.78,
          height: 0.085,
          scaleX: 1,
          scaleY: 1,
          rotationDeg: 0,
          opacity: 1,
          startMs: 140,
          enter: "easeOutCubic",
          enterDurationMs: 900,
          enterOffsetY: 0.015,
          fromValue: 0,
          toValue: (() => {
            const m = metricVal.match(/[-+]?\d+(?:\.\d+)?/);
            return m ? Number.parseFloat(m[0]) : 3.4;
          })(),
          decimals: (() => {
            const m = metricVal.match(/[-+]?\d+(?:\.(\d+))?/);
            return m && m[1] ? m[1].length : 0;
          })(),
          prefix: (() => {
            const idx = metricVal.search(/[-+]?\d/);
            return idx > 0 ? metricVal.slice(0, idx) : "";
          })(),
          suffix: (() => {
            const m = metricVal.match(/[-+]?\d+(?:\.\d+)?(.*)$/);
            return m && m[1] ? m[1] : "";
          })(),
          textColor: tpl.accent,
          subtext: metricLbl.toUpperCase(),
          fontFamily: tpl.fontDisplay,
          fontWeight: 900,
          fontSizePx: params.hasSpeakerVideo ? 78 : 88,
        },
        {
          id: "data_chart_bars",
          type: "barChart",
          x: 0.5,
          y: params.hasSpeakerVideo ? 0.305 : 0.52,
          width: 0.78,
          height: params.hasSpeakerVideo ? 0.15 : 0.28,
          scaleX: 1,
          scaleY: 1,
          rotationDeg: 0,
          opacity: 1,
          startMs: 260,
          enter: tpl.defaultEasing,
          enterDurationMs: 700,
          enterOffsetY: 0.02,
          fill: tpl.bg,
          stroke: tpl.surfaceBorder,
          strokeWidthPx: 1,
          accentColor: tpl.accent,
          textColor: tpl.inkMuted,
          radiusPx: Math.min(12, tpl.cardRadiusPx),
          items: [
            { label: "W1", value: 28, displayValue: "28", highlight: false },
            { label: "W2", value: 46, displayValue: "46", highlight: false },
            { label: "W3", value: 71, displayValue: "71", highlight: false },
            { label: "W4", value: 96, displayValue: "96", highlight: true },
          ],
        },
      ],
    },

    // Scene 3: Structured Checklist or Animated Flowchart (Diagram templates use flowchart)
    {
      id: `${tpl.id}_checklist`,
      startMs: s2End,
      endMs: s3End,
      templateId: tpl.id,
      role: tpl.id === "architect_blueprint" || tpl.id === "kinetic_diagram_flow" ? "diagram" : "checklist",
      backdrop: {
        mode: params.hasSpeakerVideo ? "transparent" : tpl.backdropMode,
        primaryColor: tpl.bg,
        secondaryColor: tpl.surface,
        accentColor: tpl.accent,
        glowX: 0.75,
        glowY: 0.3,
        glowRadius: 0.6,
        gridSpacingPx: 48,
        gridOpacity: 0.1,
      },
      videoSlot: fullVideoSlot,
      enter: { type: "fade", durationMs: 260 },
      nodes: [
        {
          id: "checklist_panel",
          type: tpl.id === "architect_blueprint" || tpl.id === "kinetic_diagram_flow" ? "flowchart" : "checklist",
          x: 0.5,
          y: params.hasSpeakerVideo ? (overlayTop ? 0.23 : 0.61) : 0.48,
          width: 0.88,
          height: params.hasSpeakerVideo ? 0.255 : 0.44,
          scaleX: 1,
          scaleY: 1,
          rotationDeg: 0,
          opacity: 1,
          startMs: 80,
          enter: tpl.defaultEasing,
          enterDurationMs: 420,
          enterOffsetY: 0.03,
          fill: tpl.surface,
          stroke: tpl.surfaceBorder,
          strokeWidthPx: tpl.borderWidthPx,
          radiusPx: tpl.cardRadiusPx,
          textColor: tpl.ink,
          accentColor: tpl.accent,
          kicker: params.title,
          fontFamily: tpl.fontBody,
          fontSizePx: 30,
          rows: bullets.map((b, idx) => ({
            label: b,
            checked: true,
            atMs: 120 + idx * 240,
            highlight: idx === bullets.length - 1,
          })),
        },
      ],
    },

    // Scene 4: Typewriter Search Bar + Clean Outro Lockup
    {
      id: `${tpl.id}_cta`,
      startMs: s3End,
      endMs: total,
      templateId: tpl.id,
      role: "cta_outro",
      backdrop: {
        mode: tpl.backdropMode,
        primaryColor: tpl.bg,
        secondaryColor: tpl.surface,
        accentColor: tpl.accent,
        glowX: 0.5,
        glowY: 0.5,
        glowRadius: 0.7,
        gridSpacingPx: 54,
        gridOpacity: 0.12,
      },
      enter: { type: "fade", durationMs: 260 },
      nodes: [
        {
          id: "outro_card",
          type: "card",
          x: 0.5,
          y: 0.44,
          width: 0.84,
          height: 0.26,
          scaleX: 1,
          scaleY: 1,
          rotationDeg: 0,
          opacity: 1,
          startMs: 0,
          enter: tpl.defaultEasing,
          enterDurationMs: 240,
          enterOffsetY: 0.03,
          fill: tpl.surface,
          stroke: tpl.surfaceBorder,
          strokeWidthPx: tpl.borderWidthPx,
          radiusPx: tpl.cardRadiusPx,
          shadowBlurPx: 26,
          shadowColor: "rgba(0,0,0,0.16)",
        },
        {
          id: "outro_heading",
          type: "text",
          x: 0.5,
          y: 0.39,
          width: 0.74,
          height: 0.1,
          scaleX: 1,
          scaleY: 1,
          rotationDeg: 0,
          opacity: 1,
          startMs: 40,
          enter: tpl.defaultEasing,
          enterDurationMs: 220,
          enterOffsetY: 0.02,
          text: params.title,
          textColor: tpl.ink,
          fontFamily: tpl.fontDisplay,
          fontWeight: 800,
          fontSizePx: 48,
          align: "center",
        },
        {
          id: "outro_typewriter",
          type: "typewriter",
          x: 0.5,
          y: 0.5,
          width: 0.68,
          height: 0.065,
          scaleX: 1,
          scaleY: 1,
          rotationDeg: 0,
          opacity: 1,
          startMs: 120,
          enter: "linear",
          enterDurationMs: 650,
          enterOffsetY: 0,
          fill: tpl.bg,
          stroke: tpl.accent,
          strokeWidthPx: tpl.borderWidthPx,
          radiusPx: tpl.cardRadiusPx > 0 ? 14 : 0,
          text: cta,
          textColor: tpl.accent,
          fontFamily: tpl.fontMono,
          fontWeight: 700,
          fontSizePx: 30,
        },
      ],
    },
  ];
}

export type BeatVisualType2D =
  | "hook"
  | "concept"
  | "counter"
  | "barChart"
  | "lineChart"
  | "flowchart"
  | "checklist"
  | "comparison"
  | "waveform"
  | "callout"
  | "cta";

export interface StoryBeat2D {
  startMs: number;
  endMs: number;
  visualType: BeatVisualType2D;
  kicker?: string;
  headline: string;
  subline?: string;
  value?: string;
  items?: string[];
  points?: number[];
  iconConcept?: string;
  leftLabel?: string;
  rightLabel?: string;
}

export const SVG_ICON_PATHS_2D: Record<string, string> = {
  shield: "M 50 10 L 82 24 V 50 C 82 70 68 84 50 92 C 32 84 18 70 18 50 V 24 Z M 36 52 L 46 62 L 66 40",
  growth: "M 10 78 L 36 54 L 56 64 L 88 20 M 70 20 L 88 20 L 88 38",
  target: "M 50 14 A 36 36 0 1 0 50 86 A 36 36 0 1 0 50 14 Z M 50 30 A 20 20 0 1 0 50 70 A 20 20 0 1 0 50 30 Z M 50 44 A 6 6 0 1 0 50 56 A 6 6 0 1 0 50 44 Z",
  funnel: "M 14 20 H 86 L 60 52 V 82 L 40 74 V 52 Z",
  rocket: "M 50 12 C 66 24 72 44 68 68 L 50 86 L 32 68 C 28 44 34 24 50 12 Z M 40 68 L 28 82 M 60 68 L 72 82 M 44 38 A 6 6 0 1 0 56 38 A 6 6 0 1 0 44 38",
  check: "M 20 52 L 42 74 L 82 28",
  lock: "M 26 46 H 74 V 84 H 26 Z M 34 46 V 34 A 16 16 0 0 1 66 34 V 46",
  bolt: "M 56 10 L 24 54 H 48 L 42 90 L 76 46 H 52 Z",
  chart: "M 18 80 H 86 M 24 62 H 36 V 80 H 24 Z M 44 44 H 56 V 80 H 44 Z M 64 24 H 76 V 80 H 64 Z",
  spark: "M 50 12 L 58 42 L 88 50 L 58 58 L 50 88 L 42 58 L 12 50 L 42 42 Z",
};

function compactLabel2D(raw: string, maxLen: number): string {
  const s = raw.trim().replace(/\s+/g, " ");
  if (s.length <= maxLen) return s;
  const words = s.split(" ");
  let acc = "";
  for (const w of words) {
    const next = acc ? `${acc} ${w}` : w;
    if (next.length <= maxLen) acc = next;
    else break;
  }
  return acc || s.slice(0, maxLen);
}

function cleanRowLabel2D(raw: string): string {
  return raw
    .trim()
    .replace(/^(?:stage|step|concept|item|rule|point|phase)\s*\d*\s*[:\-]\s*/i, "")
    .trim();
}

function isUsableCta2D(raw?: string | null): boolean {
  const s = (raw ?? "").trim();
  const letters = s.match(/[A-Za-z]/g)?.length ?? 0;
  return s.length >= 3 && s.length <= 42 && letters >= 2;
}

const GENERIC_COMPARISON_2D = new Set([
  "problem", "solution", "old", "new", "bad", "good",
  "before", "after", "left", "right", "option a", "option b",
  "item 1", "item 2", "pros", "cons", "vs", "versus",
]);

function isGenericComparison2D(raw?: string | null): boolean {
  const s = (raw ?? "").toLowerCase().replace(/[^a-z0-9\s]/g, "").trim();
  return s.length < 3 || GENERIC_COMPARISON_2D.has(s);
}

/**
 * Builds a continuous, rhythmic multi-scene full-2D motion graphic timeline from
 * Local LLM `storyBeats[]` synchronized to spoken voiceover segments (no camera footage required).
 * Automatically adapts card widths, margins & font scales across portrait (9:16), landscape (16:9),
 * square (1:1), and 4:5 formats while staying strictly within the active Pro Template palette.
 */
export function buildBeatDrivenFull2dScenes(params: {
  templateId: string;
  aspect?: "9:16" | "16:9" | "1:1" | "4:5";
  beats: StoryBeat2D[];
}): Scene2D[] {
  const tpl = getProTemplate2D(params.templateId);
  const aspect = params.aspect ?? "9:16";
  const isWide = aspect === "16:9";
  const isSquare = aspect === "1:1";
  const cardW = isWide ? 0.68 : isSquare ? 0.80 : 0.86;
  const textW = cardW - 0.08;
  const scaleF = isWide ? 0.94 : isSquare ? 0.94 : 1.0;

  return params.beats.map((b, idx) => {
    const baseBackdrop: Backdrop2D = {
      mode: tpl.backdropMode,
      primaryColor: tpl.bg,
      secondaryColor: tpl.surface,
      accentColor: tpl.accent,
      glowX: idx % 2 === 0 ? 0.5 : 0.28,
      glowY: idx % 2 === 0 ? 0.28 : 0.62,
      glowRadius: 0.65,
      gridSpacingPx: 52,
      gridOpacity: 0.13,
    };
    const kickerText = compactLabel2D((b.kicker || tpl.name).toUpperCase(), 24);
    const iconD = SVG_ICON_PATHS_2D[(b.iconConcept || "spark").toLowerCase()] ?? SVG_ICON_PATHS_2D.spark;
    const dur = Math.max(1200, b.endMs - b.startMs);

    const nodes: Scene2D["nodes"] = [
      {
        id: `b${idx}_kicker`,
        type: "pillBadge",
        x: 0.5,
        y: isWide ? 0.13 : 0.125,
        width: isWide ? 0.26 : 0.44,
        height: isWide ? 0.072 : 0.044,
        scaleX: 1,
        scaleY: 1,
        rotationDeg: 0,
        opacity: 1,
        startMs: 40,
        enter: tpl.defaultEasing,
        enterDurationMs: 260,
        enterOffsetY: 0.02,
        fill: tpl.surface,
        stroke: tpl.accent,
        strokeWidthPx: tpl.borderWidthPx,
        radiusPx: tpl.cardRadiusPx > 0 ? 99 : 0,
        text: kickerText,
        textColor: tpl.accent,
        fontFamily: tpl.fontMono,
        fontWeight: 700,
        fontSizePx: Math.round(23 * scaleF),
      },
    ];

    switch (b.visualType) {
      case "hook": {
        const hasSub = Boolean(b.subline && b.subline.trim().length > 0);
        nodes.push(
          {
            id: `b${idx}_card`,
            type: "card",
            x: 0.5,
            y: 0.40,
            width: cardW,
            height: isWide ? 0.36 : 0.29,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 1,
            startMs: 90,
            enter: tpl.defaultEasing,
            enterDurationMs: 340,
            enterOffsetY: 0.03,
            fill: tpl.surface,
            stroke: tpl.surfaceBorder,
            strokeWidthPx: tpl.borderWidthPx,
            radiusPx: tpl.cardRadiusPx,
            shadowBlurPx: 24,
            shadowColor: "rgba(0,0,0,0.18)",
          },
          {
            id: `b${idx}_headline`,
            type: "text",
            x: 0.5,
            y: hasSub ? 0.36 : 0.40,
            width: textW,
            height: isWide ? 0.20 : 0.16,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 1,
            startMs: 140,
            enter: tpl.defaultEasing,
            enterDurationMs: 340,
            enterOffsetY: 0.02,
            text: b.headline,
            textColor: tpl.ink,
            fontFamily: tpl.fontDisplay,
            fontWeight: 800,
            fontSizePx: Math.round(52 * scaleF),
            align: "center",
          },
          ...(hasSub
            ? [
                {
                  id: `b${idx}_subline`,
                  type: "text" as const,
                  x: 0.5,
                  y: isWide ? 0.48 : 0.47,
                  width: textW,
                  height: 0.07,
                  scaleX: 1,
                  scaleY: 1,
                  rotationDeg: 0,
                  opacity: 1,
                  startMs: 210,
                  enter: tpl.defaultEasing,
                  enterDurationMs: 320,
                  enterOffsetY: 0.015,
                  text: b.subline!.trim(),
                  textColor: tpl.inkMuted,
                  fontFamily: tpl.fontBody,
                  fontWeight: 600,
                  fontSizePx: Math.round(28 * scaleF),
                  align: "center" as const,
                },
              ]
            : []),
          {
            id: `b${idx}_arc`,
            type: "arc",
            x: 0.5,
            y: isWide ? 0.72 : 0.65,
            width: isWide ? 0.12 : 0.18,
            height: isWide ? 0.21 : 0.105,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 1,
            startMs: 220,
            enter: "spring",
            enterDurationMs: 650,
            enterOffsetY: 0.02,
            stroke: tpl.accent,
            strokeWidthPx: 10,
            sweepAngleDeg: 300,
            drawProgress: 1,
          },
          {
            id: `b${idx}_svg`,
            type: "svgPath",
            x: 0.5,
            y: isWide ? 0.72 : 0.65,
            width: isWide ? 0.06 : 0.09,
            height: isWide ? 0.105 : 0.052,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 1,
            startMs: 280,
            enter: "easeOutCubic",
            enterDurationMs: 520,
            enterOffsetY: 0,
            pathData: iconD,
            stroke: tpl.ink,
            strokeWidthPx: 6,
            viewBoxWidth: 100,
            viewBoxHeight: 100,
          }
        );
        break;
      }

      case "counter": {
        const rawVal = b.value || "3.2x";
        const m = rawVal.match(/[-+]?\d+(?:\.\d+)?/);
        const toNum = m ? Number.parseFloat(m[0]) : 3.2;
        const decimals = m && m[0].includes(".") ? m[0].split(".")[1].length : 0;
        const idxDigit = rawVal.search(/[-+]?\d/);
        const prefix = idxDigit > 0 ? rawVal.slice(0, idxDigit) : "";
        const mEnd = rawVal.match(/[-+]?\d+(?:\.\d+)?(.*)$/);
        const suffix = mEnd && mEnd[1] ? mEnd[1] : "";
        nodes.push(
          {
            id: `b${idx}_card`,
            type: "card",
            x: 0.5,
            y: 0.46,
            width: cardW,
            height: isWide ? 0.48 : 0.42,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 1,
            startMs: 70,
            enter: tpl.defaultEasing,
            enterDurationMs: 320,
            enterOffsetY: 0.03,
            fill: tpl.surface,
            stroke: tpl.surfaceBorder,
            strokeWidthPx: tpl.borderWidthPx,
            radiusPx: tpl.cardRadiusPx,
            shadowBlurPx: 22,
            shadowColor: "rgba(0,0,0,0.16)",
          },
          {
            id: `b${idx}_ring`,
            type: "arc",
            x: 0.5,
            y: 0.39,
            width: isWide ? 0.19 : 0.34,
            height: isWide ? 0.34 : 0.19,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 0.35,
            startMs: 120,
            enter: "easeOutCubic",
            enterDurationMs: 850,
            enterOffsetY: 0,
            stroke: tpl.accent,
            strokeWidthPx: 8,
            sweepAngleDeg: 320,
            drawProgress: 1,
          },
          {
            id: `b${idx}_counter`,
            type: "counter",
            x: 0.5,
            y: 0.39,
            width: textW,
            height: 0.14,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 1,
            startMs: 140,
            enter: "easeOutCubic",
            enterDurationMs: 950,
            enterOffsetY: 0.02,
            fromValue: 0,
            toValue: toNum,
            decimals,
            prefix,
            suffix,
            textColor: tpl.accent,
            subtext: compactLabel2D((b.subline || kickerText).toUpperCase(), 16),
            fontFamily: tpl.fontDisplay,
            fontWeight: 900,
            fontSizePx: Math.round(78 * scaleF),
          },
          {
            id: `b${idx}_headline`,
            type: "text",
            x: 0.5,
            y: isWide ? 0.61 : 0.58,
            width: textW,
            height: 0.12,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 1,
            startMs: 260,
            enter: tpl.defaultEasing,
            enterDurationMs: 360,
            enterOffsetY: 0.02,
            text: b.headline,
            textColor: tpl.ink,
            fontFamily: tpl.fontBody,
            fontWeight: 700,
            fontSizePx: Math.round(38 * scaleF),
            align: "center",
          }
        );
        break;
      }

      case "barChart": {
        const labels = b.items && b.items.length >= 2 ? b.items.slice(0, 4) : ["Claim", "Audit", "Creative", "Scale"];
        const vals = b.points && b.points.length >= labels.length ? b.points : [26, 48, 72, 96];
        nodes.push(
          {
            id: `b${idx}_card`,
            type: "card",
            x: 0.5,
            y: 0.46,
            width: cardW,
            height: isWide ? 0.54 : 0.48,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 1,
            startMs: 60,
            enter: tpl.defaultEasing,
            enterDurationMs: 340,
            enterOffsetY: 0.03,
            fill: tpl.surface,
            stroke: tpl.surfaceBorder,
            strokeWidthPx: tpl.borderWidthPx,
            radiusPx: tpl.cardRadiusPx,
            shadowBlurPx: 22,
            shadowColor: "rgba(0,0,0,0.16)",
          },
          {
            id: `b${idx}_headline`,
            type: "text",
            x: 0.5,
            y: isWide ? 0.28 : 0.30,
            width: textW,
            height: 0.1,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 1,
            startMs: 120,
            enter: tpl.defaultEasing,
            enterDurationMs: 320,
            enterOffsetY: 0.02,
            text: b.headline,
            textColor: tpl.ink,
            fontFamily: tpl.fontDisplay,
            fontWeight: 800,
            fontSizePx: Math.round(42 * scaleF),
            align: "center",
          },
          {
            id: `b${idx}_bars`,
            type: "barChart",
            x: 0.5,
            y: isWide ? 0.55 : 0.53,
            width: textW,
            height: isWide ? 0.31 : 0.27,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 1,
            startMs: 220,
            enter: tpl.defaultEasing,
            enterDurationMs: 750,
            enterOffsetY: 0.02,
            fill: tpl.bg,
            stroke: tpl.surfaceBorder,
            strokeWidthPx: 1,
            accentColor: tpl.accent,
            textColor: tpl.inkMuted,
            radiusPx: Math.min(14, tpl.cardRadiusPx),
            items: labels.map((lbl, i) => ({
              label: compactLabel2D(lbl, 13),
              value: vals[i] ?? 50,
              displayValue: String(vals[i] ?? 50),
              highlight: i === labels.length - 1,
            })),
          }
        );
        break;
      }

      case "lineChart": {
        const rawPts = b.points && b.points.length >= 2 ? b.points : [18, 26, 22, 48, 66, 94];
        const pts =
          rawPts.length === 2
            ? [
                rawPts[0],
                Math.round(rawPts[0] + (rawPts[1] - rawPts[0]) * 0.24),
                Math.round(rawPts[0] + (rawPts[1] - rawPts[0]) * 0.15),
                Math.round(rawPts[0] + (rawPts[1] - rawPts[0]) * 0.62),
                rawPts[1],
              ]
              : rawPts.length === 3
                ? [
                    rawPts[0],
                    Math.round(rawPts[0] + (rawPts[1] - rawPts[0]) * 0.45),
                    Math.max(0, Math.round(rawPts[1] - (rawPts[2] - rawPts[0]) * 0.08)),
                    Math.round((rawPts[1] + rawPts[2]) * 0.56),
                    rawPts[2],
                  ]
                : rawPts;
        nodes.push(
          {
            id: `b${idx}_card`,
            type: "card",
            x: 0.5,
            y: 0.46,
            width: cardW,
            height: isWide ? 0.54 : 0.48,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 1,
            startMs: 60,
            enter: tpl.defaultEasing,
            enterDurationMs: 340,
            enterOffsetY: 0.03,
            fill: tpl.surface,
            stroke: tpl.surfaceBorder,
            strokeWidthPx: tpl.borderWidthPx,
            radiusPx: tpl.cardRadiusPx,
            shadowBlurPx: 22,
            shadowColor: "rgba(0,0,0,0.16)",
          },
          {
            id: `b${idx}_headline`,
            type: "text",
            x: 0.5,
            y: isWide ? 0.28 : 0.30,
            width: textW,
            height: 0.1,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 1,
            startMs: 110,
            enter: tpl.defaultEasing,
            enterDurationMs: 320,
            enterOffsetY: 0.02,
            text: b.headline,
            textColor: tpl.ink,
            fontFamily: tpl.fontDisplay,
            fontWeight: 800,
            fontSizePx: Math.round(42 * scaleF),
            align: "center",
          },
          {
            id: `b${idx}_linechart`,
            type: "lineChart",
            x: 0.5,
            y: isWide ? 0.54 : 0.52,
            width: textW,
            height: isWide ? 0.28 : 0.24,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 1,
            startMs: 220,
            enter: "easeOutCubic",
            enterDurationMs: Math.min(1300, Math.round(dur * 0.55)),
            enterOffsetY: 0.015,
            fill: tpl.bg,
            stroke: tpl.surfaceBorder,
            strokeWidthPx: 5,
            accentColor: tpl.accent,
            textColor: tpl.inkMuted,
            radiusPx: Math.min(14, tpl.cardRadiusPx),
            points: pts,
          }
        );
        if (b.subline) {
          nodes.push({
            id: `b${idx}_sub`,
            type: "text",
            x: 0.5,
            y: isWide ? 0.72 : 0.67,
            width: textW,
            height: 0.06,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 1,
            startMs: 340,
            enter: tpl.defaultEasing,
            enterDurationMs: 320,
            enterOffsetY: 0.01,
            text: b.subline,
            textColor: tpl.inkMuted,
            fontFamily: tpl.fontBody,
            fontWeight: 600,
            fontSizePx: Math.round(28 * scaleF),
            align: "center",
          });
        }
        break;
      }

      case "flowchart":
      case "checklist": {
        const rowsList = (b.items && b.items.length >= 2
          ? b.items
          : ["Spot policy triggers first", "Design smart compliant creative", "Align destination landing page"]
        ).slice(0, 3);
        const panelH =
          b.visualType === "checklist"
            ? rowsList.length === 2
              ? isWide
                ? 0.34
                : 0.255
              : isWide
                ? 0.42
                : 0.315
            : rowsList.length === 2
              ? isWide
                ? 0.40
                : 0.33
              : isWide
                ? 0.52
                : 0.44;
        nodes.push({
          id: `b${idx}_panel`,
          type: b.visualType === "flowchart" ? "flowchart" : "checklist",
          x: 0.5,
          y: 0.45,
          width: cardW,
          height: panelH,
          scaleX: 1,
          scaleY: 1,
          rotationDeg: 0,
          opacity: 1,
          startMs: 70,
          enter: tpl.defaultEasing,
          enterDurationMs: 360,
          enterOffsetY: 0.03,
          fill: tpl.surface,
          stroke: tpl.surfaceBorder,
          strokeWidthPx: tpl.borderWidthPx,
          radiusPx: tpl.cardRadiusPx,
          textColor: tpl.ink,
          accentColor: tpl.accent,
          kicker: b.headline,
          fontFamily: tpl.fontBody,
          fontSizePx: Math.round(33 * scaleF),
          rows: rowsList.map((label, rIdx) => ({
            label: cleanRowLabel2D(label).slice(0, 68),
            checked: true,
            atMs: 140 + rIdx * 360,
            highlight: rIdx === rowsList.length - 1,
          })),
        });
        break;
      }

      case "comparison": {
        const leftTxt = !isGenericComparison2D(b.leftLabel)
          ? b.leftLabel!.trim()
          : b.items && b.items[0] && !isGenericComparison2D(b.items[0])
            ? b.items[0].trim()
            : "Current approach";
        const rightTxt = !isGenericComparison2D(b.rightLabel)
          ? b.rightLabel!.trim()
          : b.items && b.items[1] && !isGenericComparison2D(b.items[1])
            ? b.items[1].trim()
            : "System approach";
        nodes.push(
          {
            id: `b${idx}_headline`,
            type: "text",
            x: 0.5,
            y: isWide ? 0.25 : 0.24,
            width: cardW,
            height: 0.09,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 1,
            startMs: 80,
            enter: tpl.defaultEasing,
            enterDurationMs: 300,
            enterOffsetY: 0.02,
            text: b.headline,
            textColor: tpl.ink,
            fontFamily: tpl.fontDisplay,
            fontWeight: 800,
            fontSizePx: Math.round(44 * scaleF),
            align: "center",
          },
          {
            id: `b${idx}_left_card`,
            type: "card",
            x: isWide ? 0.30 : 0.295,
            y: 0.50,
            width: isWide ? 0.31 : 0.39,
            height: isWide ? 0.36 : 0.28,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 0.86,
            startMs: 140,
            enter: tpl.defaultEasing,
            enterDurationMs: 340,
            enterOffsetY: 0.03,
            fill: tpl.bg,
            stroke: tpl.surfaceBorder,
            strokeWidthPx: tpl.borderWidthPx,
            radiusPx: tpl.cardRadiusPx,
          },
          {
            id: `b${idx}_left_txt`,
            type: "text",
            x: isWide ? 0.30 : 0.295,
            y: 0.50,
            width: isWide ? 0.26 : 0.33,
            height: 0.22,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 1,
            startMs: 200,
            enter: tpl.defaultEasing,
            enterDurationMs: 320,
            enterOffsetY: 0.02,
            text: leftTxt,
            textColor: tpl.inkMuted,
            fontFamily: tpl.fontBody,
            fontWeight: 600,
            fontSizePx: Math.round(32 * scaleF),
            align: "center",
          },
          {
            id: `b${idx}_right_card`,
            type: "card",
            x: isWide ? 0.70 : 0.705,
            y: 0.50,
            width: isWide ? 0.31 : 0.39,
            height: isWide ? 0.36 : 0.28,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 1,
            startMs: 260,
            enter: "spring",
            enterDurationMs: 420,
            enterOffsetY: 0.03,
            fill: tpl.surface,
            stroke: tpl.accent,
            strokeWidthPx: Math.max(2, tpl.borderWidthPx),
            radiusPx: tpl.cardRadiusPx,
            shadowBlurPx: 22,
            shadowColor: "rgba(0,0,0,0.18)",
          },
          {
            id: `b${idx}_right_txt`,
            type: "text",
            x: isWide ? 0.70 : 0.705,
            y: 0.50,
            width: isWide ? 0.26 : 0.33,
            height: 0.22,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 1,
            startMs: 340,
            enter: "spring",
            enterDurationMs: 380,
            enterOffsetY: 0.02,
            text: rightTxt,
            textColor: tpl.ink,
            fontFamily: tpl.fontBody,
            fontWeight: 800,
            fontSizePx: Math.round(34 * scaleF),
            align: "center",
          }
        );
        break;
      }

      case "waveform": {
        nodes.push(
          {
            id: `b${idx}_card`,
            type: "card",
            x: 0.5,
            y: 0.45,
            width: cardW,
            height: isWide ? 0.48 : 0.38,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 1,
            startMs: 70,
            enter: tpl.defaultEasing,
            enterDurationMs: 340,
            enterOffsetY: 0.03,
            fill: tpl.surface,
            stroke: tpl.surfaceBorder,
            strokeWidthPx: tpl.borderWidthPx,
            radiusPx: tpl.cardRadiusPx,
            shadowBlurPx: 22,
            shadowColor: "rgba(0,0,0,0.16)",
          },
          {
            id: `b${idx}_wave`,
            type: "waveform",
            x: 0.5,
            y: isWide ? 0.36 : 0.36,
            width: textW * 0.85,
            height: isWide ? 0.14 : 0.095,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 1,
            startMs: 120,
            enter: "easeOutCubic",
            enterDurationMs: 320,
            enterOffsetY: 0,
            accentColor: tpl.accent,
            barsCount: 24,
          },
          {
            id: `b${idx}_headline`,
            type: "text",
            x: 0.5,
            y: isWide ? 0.56 : 0.53,
            width: textW,
            height: 0.14,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 1,
            startMs: 180,
            enter: tpl.defaultEasing,
            enterDurationMs: 340,
            enterOffsetY: 0.02,
            text: b.headline,
            textColor: tpl.ink,
            fontFamily: tpl.fontDisplay,
            fontWeight: 800,
            fontSizePx: Math.round(44 * scaleF),
            align: "center",
          }
        );
        break;
      }

      case "cta": {
        nodes.push(
          {
            id: `b${idx}_card`,
            type: "card",
            x: 0.5,
            y: 0.45,
            width: cardW,
            height: isWide ? 0.36 : 0.28,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 1,
            startMs: 40,
            enter: tpl.defaultEasing,
            enterDurationMs: 280,
            enterOffsetY: 0.03,
            fill: tpl.surface,
            stroke: tpl.surfaceBorder,
            strokeWidthPx: tpl.borderWidthPx,
            radiusPx: tpl.cardRadiusPx,
            shadowBlurPx: 26,
            shadowColor: "rgba(0,0,0,0.18)",
          },
          {
            id: `b${idx}_heading`,
            type: "text",
            x: 0.5,
            y: 0.39,
            width: textW,
            height: 0.11,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 1,
            startMs: 90,
            enter: tpl.defaultEasing,
            enterDurationMs: 280,
            enterOffsetY: 0.02,
            text: b.headline,
            textColor: tpl.ink,
            fontFamily: tpl.fontDisplay,
            fontWeight: 800,
            fontSizePx: Math.round(48 * scaleF),
            align: "center",
          },
          {
            id: `b${idx}_typewriter`,
            type: "typewriter",
            x: 0.5,
            y: isWide ? 0.53 : 0.51,
            width: textW * 0.9,
            height: isWide ? 0.09 : 0.064,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 1,
            startMs: 180,
            enter: "linear",
            enterDurationMs: 850,
            enterOffsetY: 0,
            fill: tpl.bg,
            stroke: tpl.accent,
            strokeWidthPx: tpl.borderWidthPx,
            radiusPx: tpl.cardRadiusPx > 0 ? 14 : 0,
            text: isUsableCta2D(b.value)
              ? b.value!.trim()
              : isUsableCta2D(b.subline)
                ? b.subline!.trim()
                : "FOLLOW FOR MORE",
            textColor: tpl.accent,
            fontFamily: tpl.fontMono,
            fontWeight: 700,
            fontSizePx: Math.round(28 * scaleF),
          }
        );
        break;
      }

      case "concept":
      case "callout":
      default: {
        nodes.push(
          {
            id: `b${idx}_card`,
            type: "card",
            x: 0.5,
            y: 0.45,
            width: cardW,
            height: isWide ? 0.46 : 0.36,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 1,
            startMs: 70,
            enter: tpl.defaultEasing,
            enterDurationMs: 340,
            enterOffsetY: 0.03,
            fill: tpl.surface,
            stroke: tpl.surfaceBorder,
            strokeWidthPx: tpl.borderWidthPx,
            radiusPx: tpl.cardRadiusPx,
            shadowBlurPx: 22,
            shadowColor: "rgba(0,0,0,0.16)",
          },
          {
            id: `b${idx}_svg`,
            type: "svgPath",
            x: 0.5,
            y: isWide ? 0.32 : 0.33,
            width: isWide ? 0.065 : 0.11,
            height: isWide ? 0.115 : 0.065,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 1,
            startMs: 140,
            enter: "spring",
            enterDurationMs: 520,
            enterOffsetY: 0,
            pathData: iconD,
            stroke: tpl.accent,
            strokeWidthPx: 6,
            viewBoxWidth: 100,
            viewBoxHeight: 100,
          },
          {
            id: `b${idx}_headline`,
            type: "text",
            x: 0.5,
            y: 0.47,
            width: textW,
            height: 0.15,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 1,
            startMs: 190,
            enter: tpl.defaultEasing,
            enterDurationMs: 340,
            enterOffsetY: 0.02,
            text: b.headline,
            textColor: tpl.ink,
            fontFamily: tpl.fontDisplay,
            fontWeight: 800,
            fontSizePx: Math.round(44 * scaleF),
            align: "center",
          },
          {
            id: `b${idx}_wave`,
            type: "cubicWave",
            x: 0.5,
            y: isWide ? 0.61 : 0.58,
            width: textW * 0.72,
            height: 0.028,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 0.85,
            startMs: 280,
            enter: "easeOutCubic",
            enterDurationMs: 650,
            enterOffsetY: 0,
            stroke: tpl.accent,
            strokeWidthPx: 4,
          }
        );
        if (b.subline) {
          nodes.push({
            id: `b${idx}_sub`,
            type: "text",
            x: 0.5,
            y: isWide ? 0.72 : 0.69,
            width: textW,
            height: 0.08,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            opacity: 1,
            startMs: 320,
            enter: tpl.defaultEasing,
            enterDurationMs: 320,
            enterOffsetY: 0.015,
            text: b.subline,
            textColor: tpl.inkMuted,
            fontFamily: tpl.fontBody,
            fontWeight: 600,
            fontSizePx: Math.round(28 * scaleF),
            align: "center",
          });
        }
        break;
      }
    }

    const mappedRole: Scene2D["role"] =
      b.visualType === "hook"
        ? "hook"
        : b.visualType === "cta"
          ? "cta_outro"
          : b.visualType === "barChart" || b.visualType === "lineChart" || b.visualType === "counter"
            ? "data_chart"
            : b.visualType === "checklist"
              ? "checklist"
              : b.visualType === "flowchart"
                ? "diagram"
                : b.visualType === "comparison"
                  ? "comparison"
                  : b.visualType === "concept" || b.visualType === "callout"
                    ? "explainer"
                    : "custom";

    return {
      id: `${tpl.id}_beat_${idx + 1}_${b.visualType}`,
      startMs: b.startMs,
      endMs: b.endMs,
      templateId: tpl.id,
      role: mappedRole,
      backdrop: baseBackdrop,
      enter: { type: idx === 0 ? "fade" : "slide_up", durationMs: 240 },
      nodes,
    };
  });
}
