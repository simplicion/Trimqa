/**
 * MIT-attributed CaptionCat ECS JSON -> CaptionStyleV2 converter.
 *
 * Adapted from the schema format published by ItisShikhar/captioncat
 * Copyright (c) 2026 Shikhar Srivastava — MIT License.
 *
 * Zero Node Skia / FFmpeg / Chromium runtime dependency: converts declarative
 * CaptionCat `schemaVersion: 1` preset JSON into 180 Social Studio's native
 * `CaptionStyleV2` spec (rendered at 60 FPS on Android/iOS via Flutter/Media3)
 * with strict Google Fonts OFL-1.1 / Apache-2.0 allowlist mapping.
 */
import { z } from "zod";
import {
  CaptionStyleV2Schema,
  EDITABLE_FIELDS,
  type CaptionStyleV2,
  type CaptionTypography,
} from "./caption-style-v2";

const NamedColorHex: Readonly<Record<string, string>> = {
  white: "#FFFFFF",
  black: "#000000",
  yellow: "#FFFF00",
  red: "#EF4444",
  green: "#22C55E",
  lime: "#2CFF05",
  blue: "#3B82F6",
  cyan: "#06B6D4",
  magenta: "#EC4899",
  orange: "#F97316",
  purple: "#A855F7",
  pink: "#F472B6",
  gold: "#FFD700",
  gray: "#9CA3AF",
  grey: "#9CA3AF",
  transparent: "#00000000",
};

/** Maps common CaptionCat/system font stacks onto our bundled Google Fonts OFL-1.1 / Apache-2.0 allowlist. */
const FONT_FAMILY_MAP: Readonly<Record<string, string>> = {
  inter: "Inter",
  arimo: "Inter",
  "helvetica neue": "Inter",
  helvetica: "Inter",
  arial: "Inter",
  "sans-serif": "Inter",
  roboto: "Roboto",
  poppins: "Poppins",
  montserrat: "Montserrat",
  outfit: "Outfit",
  syne: "Syne",
  "space grotesk": "Space Grotesk",
  kanit: "Kanit",
  anton: "Anton",
  bangers: "Anton",
  "bebas neue": "Bebas Neue",
  impact: "Anton",
  "playfair display": "Playfair Display",
  baskerville: "Playfair Display",
  georgia: "Playfair Display",
  "dm serif text": "Playfair Display",
  "times new roman": "Playfair Display",
  times: "Playfair Display",
  serif: "Playfair Display",
  "courier prime": "Courier Prime",
  courier: "Courier Prime",
  "sour gummy": "Outfit",
  "noto sans": "Noto Sans",
  "noto serif": "Noto Serif",
};

export interface EcsEntityNode {
  entity: string;
  id: string;
  forEntityId?: string;
  styleSource?: string;
  components?: Array<Record<string, unknown>>;
  effects?: Array<Record<string, unknown>>;
  children?: EcsEntityNode[];
}

export const EcsEntityNodeSchema: z.ZodType<EcsEntityNode> = z.lazy(() =>
  z.object({
    entity: z.string().min(1),
    id: z.string().min(1),
    forEntityId: z.string().optional(),
    styleSource: z.string().optional(),
    components: z.array(z.record(z.unknown())).optional(),
    effects: z.array(z.record(z.unknown())).optional(),
    children: z.array(EcsEntityNodeSchema).optional(),
  })
);

export const CaptionCatPresetSchema = z.object({
  id: z.string().min(1),
  name: z.string().min(1).optional(),
  schemaVersion: z.literal(1),
  timing: z.record(z.unknown()).optional(),
  captionLayout: z.record(z.unknown()).optional(),
  stateWindow: z.record(z.unknown()).optional(),
  metadata: z.record(z.unknown()).optional(),
  preview: z.record(z.unknown()).optional(),
  design: EcsEntityNodeSchema.refine((d) => d.entity === "viewport", {
    message: "design.entity must be 'viewport'",
  }),
});

export type CaptionCatPreset = z.infer<typeof CaptionCatPresetSchema>;

export function isCaptionCatPresetJson(raw: unknown): boolean {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return false;
  const o = raw as Record<string, unknown>;
  return (
    o.schemaVersion === 1 &&
    typeof o.design === "object" &&
    o.design !== null &&
    (o.design as Record<string, unknown>).entity === "viewport"
  );
}

const byteHex = (n: number) => Math.max(0, Math.min(255, Math.round(n))).toString(16).padStart(2, "0").toUpperCase();

/** Parses `#RGB`, `#RRGGBB`, `#RRGGBBAA`, `rgb(...)`, `rgba(...)` (incl. 3-arg CaptionCat quirk), or CSS named colors. */
export function parseCssColorToHex(input: unknown): string | null {
  if (typeof input !== "string") return null;
  const s = input.trim().toLowerCase();
  if (!s) return null;
  if (NamedColorHex[s]) return NamedColorHex[s];

  if (/^#[0-9a-f]{3}$/.test(s)) {
    return `#${s[1]}${s[1]}${s[2]}${s[2]}${s[3]}${s[3]}`.toUpperCase();
  }
  if (/^#[0-9a-f]{6}$/.test(s) || /^#[0-9a-f]{8}$/.test(s)) {
    return s.toUpperCase();
  }

  const rgbMatch = s.match(/^rgba?\(\s*([\d.]+)\s*,\s*([\d.]+)\s*,\s*([\d.]+)(?:\s*,\s*([\d.]+))?\s*\)$/);
  if (rgbMatch) {
    const r = byteHex(Number(rgbMatch[1]));
    const g = byteHex(Number(rgbMatch[2]));
    const b = byteHex(Number(rgbMatch[3]));
    if (rgbMatch[4] === undefined) return `#${r}${g}${b}`;
    const a = Number(rgbMatch[4]);
    const alpha = a <= 1 ? byteHex(a * 255) : byteHex(a);
    return alpha === "FF" ? `#${r}${g}${b}` : `#${r}${g}${b}${alpha}`;
  }
  return null;
}

export function mapCaptionCatFontToAllowlist(families: unknown, warnings?: string[]): string {
  const list = Array.isArray(families) ? families : typeof families === "string" ? [families] : [];
  for (const raw of list) {
    if (typeof raw !== "string") continue;
    const mapped = FONT_FAMILY_MAP[raw.trim().toLowerCase()];
    if (mapped) return mapped;
  }
  if (list.length > 0 && warnings) {
    warnings.push(`Font stack [${list.join(", ")}] fell back to Inter (OFL-1.1).`);
  }
  return "Inter";
}

function leafValue(node: unknown): unknown {
  if (!node || typeof node !== "object" || Array.isArray(node)) return undefined;
  const o = node as Record<string, unknown>;
  if ("value" in o) return o.value;
  return undefined;
}

function findEntity(root: EcsEntityNode, predicate: (e: EcsEntityNode) => boolean): EcsEntityNode | undefined {
  if (predicate(root)) return root;
  for (const ch of root.children ?? []) {
    const found = findEntity(ch, predicate);
    if (found) return found;
  }
  return undefined;
}

function findComp(entity: EcsEntityNode | undefined, name: string): Record<string, unknown> | undefined {
  return entity?.components?.find((c) => c.component === name);
}

function findAllComps(entity: EcsEntityNode | undefined, name: string): Array<Record<string, unknown>> {
  return entity?.components?.filter((c) => c.component === name) ?? [];
}

function findEffect(
  entity: EcsEntityNode | undefined,
  compName: string | null,
  effectName: string
): Record<string, unknown> | undefined {
  if (compName) {
    const comp = findComp(entity, compName);
    const effects = (comp?.effects as Array<Record<string, unknown>> | undefined) ?? [];
    const hit = effects.find((e) => e.effect === effectName);
    if (hit) return hit;
  }
  return entity?.effects?.find((e) => e.effect === effectName);
}

function extractPaintFill(
  paintNode: unknown
): { type: "solid"; color: string } | { type: "gradient"; top: string; bottom: string } | null {
  const val = leafValue(paintNode);
  if (!val || typeof val !== "object" || Array.isArray(val)) return null;
  const p = val as Record<string, unknown>;
  if (p.type === "solid") {
    const hex = parseCssColorToHex(p.color);
    return hex ? { type: "solid", color: hex } : null;
  }
  if ((p.type === "linear-gradient" || p.type === "radial-gradient") && Array.isArray(p.stops) && p.stops.length > 0) {
    const first = parseCssColorToHex((p.stops[0] as Record<string, unknown>)?.color);
    const last = parseCssColorToHex((p.stops[p.stops.length - 1] as Record<string, unknown>)?.color);
    if (first && last) {
      if (first !== last) return { type: "gradient", top: first, bottom: last };
      // Multi-stop mirrored gradients (e.g. #fff -> #fd0053 -> #fff): preserve middle accent stop.
      const mid = p.stops
        .map((s) => parseCssColorToHex((s as Record<string, unknown>)?.color))
        .find((c): c is string => Boolean(c && c !== first));
      return mid ? { type: "gradient", top: first, bottom: mid } : { type: "solid", color: first };
    }
  }
  return null;
}

function clamp(n: number, min: number, max: number): number {
  return Math.max(min, Math.min(max, n));
}

function toHex6(hex: string | null | undefined, fallback: string): string {
  if (!hex) return fallback;
  return hex.length >= 7 ? hex.slice(0, 7) : fallback;
}

function alphaOfHex(hex: string | null | undefined, fallback = 1): number {
  if (!hex || hex.length !== 9) return fallback;
  return Math.round((parseInt(hex.slice(7, 9), 16) / 255) * 100) / 100;
}

export interface CaptionCatImportResult {
  id: string;
  name: string;
  styleV2: CaptionStyleV2;
  warnings: string[];
  sourceAttribution: string;
}

/**
 * Converts a CaptionCat `schemaVersion: 1` ECS preset document into a validated `CaptionStyleV2` spec.
 */
export function convertCaptionCatPresetToV2(
  raw: unknown,
  opts?: { overrideId?: string; overrideName?: string; sizeScale?: number }
): CaptionCatImportResult {
  const doc = CaptionCatPresetSchema.parse(raw);
  const warnings: string[] = [];

  const page = findEntity(doc.design, (e) => e.entity === "page");
  const rowDefault = findEntity(doc.design, (e) => e.id === "row:default" || e.entity === "row");
  const wordDefault = findEntity(doc.design, (e) => e.id === "word:default");
  const wordCurrent = findEntity(doc.design, (e) => e.id === "word:current");
  const activeEnt = wordCurrent && wordCurrent.styleSource !== "default" ? wordCurrent : undefined;

  const textProps = ((findComp(wordDefault, "text")?.props as Record<string, unknown> | undefined) ?? {});
  const fontProps = ((findComp(wordDefault, "font")?.props as Record<string, unknown> | undefined) ?? {});
  const activeTextProps = ((findComp(activeEnt, "text")?.props as Record<string, unknown> | undefined) ?? {});
  const activeFontProps = ((findComp(activeEnt, "font")?.props as Record<string, unknown> | undefined) ?? {});

  // Typography
  const fontFamily = mapCaptionCatFontToAllowlist(
    leafValue(fontProps.family) ?? leafValue(activeFontProps.family),
    warnings
  );
  const rawSize = Number(leafValue(fontProps.size) ?? leafValue(activeFontProps.size) ?? 52);
  const sizeScale = opts?.sizeScale ?? 1;
  const sizePx = Math.round(clamp((Number.isFinite(rawSize) ? rawSize : 52) * sizeScale, 16, 140));
  const rawWeight = Number(leafValue(fontProps.weight) ?? leafValue(activeFontProps.weight) ?? 700);
  const weight = Math.round(clamp(Number.isFinite(rawWeight) ? rawWeight : 700, 100, 900) / 100) * 100;

  const rawCase = String(leafValue(textProps.caseTransform) ?? leafValue(activeTextProps.caseTransform) ?? "none").toLowerCase();
  const textCase: CaptionTypography["case"] =
    rawCase === "uppercase" || rawCase === "upper"
      ? "upper"
      : rawCase === "capitalize" || rawCase === "title"
      ? "title"
      : "none";

  const rawSpacing = Number(leafValue(textProps.letterSpacing) ?? 0);
  const letterSpacingEm = Number.isFinite(rawSpacing)
    ? Math.round(clamp(rawSpacing / Math.max(sizePx, 24), -0.06, 0.25) * 1000) / 1000
    : 0;

  // Fill
  const fill = extractPaintFill(textProps.color) ?? { type: "solid" as const, color: "#FFFFFF" };
  const fillBaseHex = fill.type === "solid" ? toHex6(fill.color, "#FFFFFF") : toHex6(fill.top, "#FFFFFF");

  // Stroke
  const strokeEff = findEffect(wordDefault, "text", "stroke") ?? findEffect(activeEnt, "text", "stroke");
  const strokeProps = (strokeEff?.props as Record<string, unknown> | undefined) ?? {};
  const strokeEnabled = leafValue(strokeProps.enabled) !== false && Boolean(strokeEff);
  const strokeFill = extractPaintFill(strokeProps.color);
  const strokeWidth = Number(leafValue(strokeProps.width) ?? 0);
  const strokes =
    strokeEnabled && strokeFill && Number.isFinite(strokeWidth) && strokeWidth > 0
      ? [
          {
            color: strokeFill.type === "solid" ? toHex6(strokeFill.color, "#000000") : toHex6(strokeFill.top, "#000000"),
            widthPx: Math.round(clamp(strokeWidth, 1, 20) * 10) / 10,
            join: "round" as const,
          },
        ]
      : [];

  // Shadow
  const shadowEff = findEffect(wordDefault, "text", "shadow") ?? findEffect(activeEnt, "text", "shadow");
  const shadowProps = (shadowEff?.props as Record<string, unknown> | undefined) ?? {};
  const shadowEnabled = leafValue(shadowProps.enabled) !== false && Boolean(shadowEff);
  const shadowOffset = (leafValue(shadowProps.offset) as { x?: number; y?: number } | undefined) ?? {};
  const shadowFill = extractPaintFill(shadowProps.color);
  const shadowHex = shadowFill
    ? shadowFill.type === "solid"
      ? shadowFill.color
      : shadowFill.top
    : "#000000B3";
  const rawBlur = leafValue(shadowProps.blurRadius);
  const shadow = shadowEnabled
    ? {
        xPx: Math.round(clamp(Number(shadowOffset.x ?? 0), -40, 40)),
        yPx: Math.round(clamp(Number(shadowOffset.y ?? 3), -40, 40)),
        blurPx: Math.round(clamp(Number(rawBlur ?? 4), 0, 40)),
        color: shadowHex === "#00000000" ? "#00000080" : shadowHex,
      }
    : null;

  // Glow
  const glowEff =
    findEffect(wordDefault, "text", "glow") ??
    findEffect(activeEnt, "text", "glow") ??
    findEffect(findEntity(doc.design, (e) => e.id === "word:previous"), "text", "glow");
  const glowProps = (glowEff?.props as Record<string, unknown> | undefined) ?? {};
  const glowFill = extractPaintFill(glowProps.color);
  const glow =
    glowEff && leafValue(glowProps.enabled) !== false && glowFill
      ? {
          radiusPx: Math.round(clamp(Number(leafValue(glowProps.blurRadius) ?? leafValue(glowProps.radius) ?? 12), 2, 40)),
          color: glowFill.type === "solid" ? toHex6(glowFill.color, "#FFFFFF") : toHex6(glowFill.top, "#FFFFFF"),
          strength: 0.55,
        }
      : null;

  // Page background pill
  const pageBgComp = findComp(page, "backgroundStyle");
  const pageBgProps = (pageBgComp?.props as Record<string, unknown> | undefined) ?? {};
  const pageBgFill = leafValue(pageBgProps.enabled) === false ? null : extractPaintFill(pageBgProps.fill);
  const pageBgHex = pageBgFill ? (pageBgFill.type === "solid" ? pageBgFill.color : pageBgFill.top) : null;
  const pageBgPaddingObj = (pageBgProps.bandPadding as Record<string, unknown> | undefined) ?? {};
  const padTop = Number(leafValue(pageBgPaddingObj.top) ?? 12);
  const bgRadius = Number(leafValue(pageBgProps.borderRadius) ?? 12);
  const background =
    pageBgHex && pageBgHex !== "#00000000"
      ? {
          mode: "pill" as const,
          color: toHex6(pageBgHex, "#000000"),
          paddingPx: Math.round(clamp(Number.isFinite(padTop) ? padTop : 12, 4, 40)),
          radiusPx: Math.round(clamp(Number.isFinite(bgRadius) ? bgRadius : 12, 0, 48)),
          opacity: clamp(alphaOfHex(pageBgHex, 0.92), 0.15, 1),
        }
      : { mode: "none" as const };

  // Active word state & background box
  const activeFill = extractPaintFill(activeTextProps.color);
  const activeBgComp = findComp(activeEnt, "backgroundStyle");
  const activeBgProps = (activeBgComp?.props as Record<string, unknown> | undefined) ?? {};
  const activeBgFill = leafValue(activeBgProps.enabled) === false ? null : extractPaintFill(activeBgProps.fill);
  const activeBgHex = activeBgFill ? (activeBgFill.type === "solid" ? activeBgFill.color : activeBgFill.top) : null;

  const activeColor = activeFill
    ? toHex6(activeFill.type === "solid" ? activeFill.color : activeFill.top, fillBaseHex)
    : null;
  const activeWordBox =
    activeBgHex && activeBgHex !== "#00000000"
      ? {
          color: toHex6(activeBgHex, "#FFD900"),
          paddingPx: 10,
          radiusPx: 10,
        }
      : null;

  // Motion mapping
  const pageAnims = findAllComps(page, "animation");
  const activeAnims = findAllComps(activeEnt, "animation");
  const hasWipe = Boolean(findEffect(activeEnt, null, "wipeReveal") || findEffect(rowDefault, null, "wipeReveal"));
  const hasBlur = Boolean(findEffect(activeEnt, null, "blur") || findEffect(page, null, "blur"));
  const enterAnim = activeAnims.find((a) => a.phase === "enter") ?? pageAnims.find((a) => a.phase === "enter");
  const enterPreset = String(enterAnim?.preset ?? "").toLowerCase();
  const enterDurMs = Math.round(clamp(Number(enterAnim?.durationSeconds ?? 0.18) * 1000, 80, 600));

  const groupEnterType = hasWipe
    ? "mask-wipe"
    : enterPreset === "slide"
    ? "slide-up"
    : enterPreset === "pop"
    ? "pop"
    : hasBlur
    ? "blur-in"
    : "fade";

  const activeWordType = activeWordBox
    ? "box-slide"
    : hasWipe
    ? "color-sweep"
    : activeColor && activeColor !== fillBaseHex
    ? "scale-spring"
    : "color-sweep";

  // Grouping
  const rowsCfg = (doc.captionLayout?.rowsPerPage as Record<string, unknown> | undefined) ?? {};
  const maxLines: 1 | 2 = Number(rowsCfg.count ?? 2) <= 1 ? 1 : 2;
  const breaking = (doc.captionLayout?.breaking as Record<string, unknown> | undefined) ?? {};
  const pauseSec = Number(breaking.rowBreakPauseThresholdSeconds ?? 0.35);
  const pauseBreakMs = Math.round(clamp((Number.isFinite(pauseSec) ? pauseSec : 0.35) * 1000, 120, 2000));

  const safeId = opts?.overrideId ?? `CC_${doc.id.replace(/[^a-zA-Z0-9]+/g, "_").toUpperCase()}`;
  const safeName = (opts?.overrideName ?? doc.name ?? doc.id).trim();
  const accentForEmphasis =
    activeWordBox?.color ?? (activeColor && activeColor !== fillBaseHex ? activeColor : "#F7C204");

  const styleV2 = CaptionStyleV2Schema.parse({
    version: 2,
    typography: {
      fonts: { latin: fontFamily },
      weight,
      sizePx,
      sizeRangePx: {
        min: Math.max(16, Math.round(sizePx * 0.65)),
        max: Math.min(140, Math.round(sizePx * 1.45)),
      },
      letterSpacingEm,
      lineHeight: maxLines === 1 ? 1.05 : 1.12,
      case: textCase,
    },
    paint: {
      fill,
      strokes,
      shadow,
      glow,
      background,
    },
    words: {
      resting: { scale: 1, opacity: activeEnt ? 0.92 : 1 },
      active: {
        color: activeColor,
        scale: activeWordType === "scale-spring" ? 1.08 : 1.03,
        opacity: 1,
        background: activeWordBox,
      },
      spoken: { opacity: 0.95 },
      emphasis: { color: accentForEmphasis, scale: 1.08 },
    },
    motion: {
      groupEnter: { type: groupEnterType, durationMs: enterDurMs, easing: { type: "cubic", mode: "out" } },
      groupExit: { type: "fade", durationMs: 120, easing: { type: "cubic", mode: "out" } },
      wordEnter: { type: "none", staggerMs: 0, durationMs: 150 },
      activeWord: { type: activeWordType, durationMs: 150 },
      intensity: 1,
    },
    layout: {
      position: "lower-third",
      maxLines,
      align: "center",
      safeZone: "reels",
      faceAvoid: true,
    },
    grouping: {
      mode: "phrase",
      maxWords: maxLines === 1 ? 3 : 4,
      pauseBreakMs,
    },
    emphasis: {
      policy: activeWordBox || (activeColor && activeColor !== fillBaseHex) ? "auto-keyword" : "none",
      colors: { emphasis: accentForEmphasis },
      maxPerGroup: 1,
      emoji: false,
    },
    editable: [...EDITABLE_FIELDS],
  });

  return {
    id: safeId,
    name: safeName,
    styleV2,
    warnings,
    sourceAttribution: "Format adapted from ItisShikhar/captioncat (MIT, Copyright 2026 Shikhar Srivastava)",
  };
}
