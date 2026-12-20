import { z } from "zod";

export const EASING_2D_TYPES = [
  "linear",
  "easeInQuad",
  "easeOutCubic",
  "easeInOutCubic",
  "easeOutBack",
  "spring",
] as const;

export const Easing2DSchema = z.enum(EASING_2D_TYPES);
export type Easing2D = z.infer<typeof Easing2DSchema>;

const hexOrRgba = z.string().min(4).max(64);
const ms = z.number().int().nonnegative();

export const Keyframe2DSchema = z.object({
  atMs: ms,
  x: z.number().optional(),
  y: z.number().optional(),
  scaleX: z.number().min(0).max(5).optional(),
  scaleY: z.number().min(0).max(5).optional(),
  rotationDeg: z.number().min(-720).max(720).optional(),
  opacity: z.number().min(0).max(1).optional(),
  progress: z.number().min(0).max(1).optional(),
  easing: Easing2DSchema.default("easeOutCubic").optional(),
});

export type Keyframe2D = z.infer<typeof Keyframe2DSchema>;

export const BaseNode2DSchema = z.object({
  id: z.string().min(1).max(80),
  /** Center X in normalized canvas coordinates (0.0 = left, 0.5 = center, 1.0 = right). */
  x: z.number().min(-0.5).max(1.5).default(0.5),
  /** Center Y in normalized canvas coordinates (0.0 = top, 0.5 = center, 1.0 = bottom). */
  y: z.number().min(-0.5).max(1.5).default(0.5),
  width: z.number().min(0).max(2).default(0.8),
  height: z.number().min(0).max(2).default(0.18),
  scaleX: z.number().min(0).max(5).default(1),
  scaleY: z.number().min(0).max(5).default(1),
  rotationDeg: z.number().min(-720).max(720).default(0),
  opacity: z.number().min(0).max(1).default(1),
  startMs: ms.default(0),
  endMs: ms.optional(),
  enter: Easing2DSchema.default("easeOutCubic").optional(),
  enterDurationMs: ms.max(3000).default(360).optional(),
  enterOffsetY: z.number().min(-0.5).max(0.5).default(0.03).optional(),
  keyframes: z.array(Keyframe2DSchema).max(24).optional(),
  fill: hexOrRgba.optional(),
  stroke: hexOrRgba.optional(),
  strokeWidthPx: z.number().min(0).max(40).default(0).optional(),
  radiusPx: z.number().min(0).max(200).default(0).optional(),
  shadowBlurPx: z.number().min(0).max(80).default(0).optional(),
  shadowColor: hexOrRgba.optional(),
});

export const ChartBarItemSchema = z.object({
  label: z.string().min(1).max(40),
  value: z.number(),
  displayValue: z.string().max(24).optional(),
  highlight: z.boolean().default(false).optional(),
});

export const ChecklistRowSchema = z.object({
  label: z.string().min(1).max(90),
  detail: z.string().max(80).optional(),
  checked: z.boolean().default(true).optional(),
  atMs: ms.optional(),
  highlight: z.boolean().default(false).optional(),
});

export const LeafNode2DSchema = BaseNode2DSchema.extend({
  type: z.enum([
    "rect",
    "card",
    "circle",
    "ring",
    "arc",
    "line",
    "arrow",
    "cubicWave",
    "svgPath",
    "text",
    "typewriter",
    "counter",
    "barChart",
    "lineChart",
    "checklist",
    "flowchart",
    "waveform",
    "pillBadge",
  ]),
  // Vector / SVG Path fields
  pathData: z.string().max(4000).optional(),
  viewBoxWidth: z.number().positive().default(100).optional(),
  viewBoxHeight: z.number().positive().default(100).optional(),
  sweepAngleDeg: z.number().min(-360).max(360).default(270).optional(),
  drawProgress: z.number().min(0).max(1).default(1).optional(),
  // Line / Arrow coordinates relative to box or canvas
  x2: z.number().min(-0.5).max(1.5).optional(),
  y2: z.number().min(-0.5).max(1.5).optional(),
  // Text / Counter / Typewriter fields
  text: z.string().max(600).optional(),
  subtext: z.string().max(400).optional(),
  fontFamily: z.string().max(64).default("Inter").optional(),
  fontWeight: z.number().int().min(100).max(900).default(700).optional(),
  fontSizePx: z.number().min(10).max(320).default(44).optional(),
  align: z.enum(["left", "center", "right"]).default("center").optional(),
  textColor: hexOrRgba.optional(),
  accentColor: hexOrRgba.optional(),
  fromValue: z.number().optional(),
  toValue: z.number().optional(),
  prefix: z.string().max(16).optional(),
  suffix: z.string().max(16).optional(),
  decimals: z.number().int().min(0).max(4).default(0).optional(),
  // Structured Charts / Checklists / Waveforms
  items: z.array(ChartBarItemSchema).max(16).optional(),
  points: z.array(z.number()).max(64).optional(),
  rows: z.array(ChecklistRowSchema).max(12).optional(),
  barsCount: z.number().int().min(4).max(48).default(20).optional(),
  kicker: z.string().max(48).optional(),
});

export type LeafNode2D = z.infer<typeof LeafNode2DSchema>;

export const GroupNode2DSchema = BaseNode2DSchema.extend({
  type: z.literal("group"),
  clipRadiusPx: z.number().min(0).max(200).optional(),
  children: z.array(LeafNode2DSchema).max(32).default([]),
});

export type GroupNode2D = z.infer<typeof GroupNode2DSchema>;
export const Node2DSchema = z.union([LeafNode2DSchema, GroupNode2DSchema]);
export type Node2D = z.infer<typeof Node2DSchema>;

export const Backdrop2DSchema = z.object({
  mode: z
    .enum([
      "transparent",
      "solid",
      "linearGradient",
      "radialGlow",
      "dotGrid",
      "lineGrid",
    ])
    .default("transparent"),
  primaryColor: hexOrRgba.default("#09090B"),
  secondaryColor: hexOrRgba.optional(),
  accentColor: hexOrRgba.optional(),
  glowX: z.number().min(0).max(1).default(0.5).optional(),
  glowY: z.number().min(0).max(1).default(0.22).optional(),
  glowRadius: z.number().min(0.1).max(2).default(0.65).optional(),
  gridSpacingPx: z.number().min(16).max(160).default(48).optional(),
  gridOpacity: z.number().min(0).max(1).default(0.08).optional(),
});

export type Backdrop2D = z.infer<typeof Backdrop2DSchema>;

export const VideoSlot2DSchema = z.object({
  layout: z
    .enum([
      "none",
      "fullscreen",
      "split_bottom",
      "split_top",
      "pip_bottom_right",
      "pip_top_right",
      "circle_bottom",
    ])
    .default("fullscreen"),
  /** Split boundary from top (e.g. 0.41 = top 41% 2D UI, bottom 59% talking head). */
  splitRatio: z.number().min(0.2).max(0.8).default(0.42).optional(),
  dividerColor: hexOrRgba.optional(),
  dividerWave: z.boolean().default(true).optional(),
  borderRadiusPx: z.number().min(0).max(200).default(24).optional(),
  borderColor: hexOrRgba.optional(),
  borderWidthPx: z.number().min(0).max(20).default(2).optional(),
});

export type VideoSlot2D = z.infer<typeof VideoSlot2DSchema>;

export const SceneTransition2DSchema = z.object({
  type: z.enum(["none", "fade", "slide_up", "slide_left", "scale_pop", "wipe"]).default("fade"),
  durationMs: ms.max(1500).default(280),
});

export const Scene2DSchema = z.object({
  id: z.string().min(1).max(80),
  startMs: ms,
  endMs: ms,
  templateId: z.string().max(64).optional(),
  role: z
    .enum([
      "hook",
      "title_slide",
      "explainer",
      "split_demo",
      "data_chart",
      "comparison",
      "diagram",
      "checklist",
      "cta_outro",
      "custom",
    ])
    .default("custom")
    .optional(),
  backdrop: Backdrop2DSchema.default({ mode: "transparent", primaryColor: "#09090B" }),
  videoSlot: VideoSlot2DSchema.optional(),
  nodes: z.array(Node2DSchema).max(48).default([]),
  enter: SceneTransition2DSchema.optional(),
  exit: SceneTransition2DSchema.optional(),
  safeZoneAvoidFace: z.boolean().default(true).optional(),
});

export type Scene2D = z.infer<typeof Scene2DSchema>;

// ---------------------------------------------------------------------------
// Deterministic pure-math easing & pose evaluator (mirrored in Dart & Kotlin)
// ---------------------------------------------------------------------------

export function evalSpring(tNorm: number, stiffness = 220, damping = 20): number {
  const t = Math.max(0, Math.min(1, tNorm));
  if (t <= 0) return 0;
  if (t >= 1) return 1;
  const omega = Math.sqrt(Math.max(1, stiffness));
  const zeta = Math.min(1.5, Math.max(0.25, damping / (2 * omega)));
  const wd = omega * Math.sqrt(Math.max(0.01, 1 - zeta * zeta));
  const scaledT = t * 0.72;
  const val = 1 - Math.exp(-zeta * omega * scaledT) * (Math.cos(wd * scaledT) + ((zeta * omega) / wd) * Math.sin(wd * scaledT));
  const endVal = 1 - Math.exp(-zeta * omega * 0.72) * (Math.cos(wd * 0.72) + ((zeta * omega) / wd) * Math.sin(wd * 0.72));
  return endVal !== 0 ? val / endVal : val;
}

export function evalEasing2D(tRaw: number, curve: Easing2D = "easeOutCubic"): number {
  const t = Math.max(0, Math.min(1, tRaw));
  switch (curve) {
    case "linear":
      return t;
    case "easeInQuad":
      return t * t;
    case "easeOutCubic": {
      const u = 1 - t;
      return 1 - u * u * u;
    }
    case "easeInOutCubic":
      return t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2;
    case "easeOutBack": {
      const c1 = 1.70158;
      const c3 = c1 + 1;
      return 1 + c3 * Math.pow(t - 1, 3) + c1 * Math.pow(t - 1, 2);
    }
    case "spring":
      return evalSpring(t);
  }
}

export interface Node2DPose {
  visible: boolean;
  x: number;
  y: number;
  scaleX: number;
  scaleY: number;
  rotationDeg: number;
  opacity: number;
  progress: number;
}

export function evalNodePose2D(
  node: z.infer<typeof BaseNode2DSchema>,
  sceneRelMs: number,
  sceneDurationMs: number
): Node2DPose {
  const nodeStart = node.startMs ?? 0;
  const nodeEnd = node.endMs ?? sceneDurationMs;
  if (sceneRelMs < nodeStart || sceneRelMs >= nodeEnd) {
    return { visible: false, x: node.x, y: node.y, scaleX: node.scaleX, scaleY: node.scaleY, rotationDeg: node.rotationDeg, opacity: 0, progress: 0 };
  }

  const localMs = sceneRelMs - nodeStart;
  const enterDur = Math.max(1, node.enterDurationMs ?? 360);
  const rawEnter = Math.min(1, Math.max(0, localMs / enterDur));
  const eEnter = evalEasing2D(rawEnter, node.enter ?? "easeOutCubic");

  const interp = (base: number, pick: (k: Keyframe2D) => number | undefined): number => {
    const ks = (node.keyframes ?? []).filter((k) => pick(k) !== undefined).sort((a, b) => a.atMs - b.atMs);
    if (!ks.length) return base;
    if (localMs <= ks[0].atMs) return pick(ks[0])!;
    if (localMs >= ks[ks.length - 1].atMs) return pick(ks[ks.length - 1])!;
    for (let i = 0; i < ks.length - 1; i++) {
      const a = ks[i];
      const b = ks[i + 1];
      if (localMs >= a.atMs && localMs <= b.atMs) {
        const span = Math.max(1, b.atMs - a.atMs);
        const eased = evalEasing2D((localMs - a.atMs) / span, b.easing ?? "easeOutCubic");
        const va = pick(a)!;
        const vb = pick(b)!;
        return va + (vb - va) * eased;
      }
    }
    return base;
  };

  const baseY = interp(node.y, (k) => k.y);
  const enterDy = (1 - eEnter) * (node.enterOffsetY ?? 0.03);
  const baseOpacity = interp(node.opacity, (k) => k.opacity);
  const fadeAlpha = Math.min(1, rawEnter * 1.35);

  return {
    visible: true,
    x: interp(node.x, (k) => k.x),
    y: baseY + enterDy,
    scaleX: interp(node.scaleX, (k) => k.scaleX) * (0.94 + 0.06 * eEnter),
    scaleY: interp(node.scaleY, (k) => k.scaleY) * (0.94 + 0.06 * eEnter),
    rotationDeg: interp(node.rotationDeg, (k) => k.rotationDeg),
    opacity: Math.max(0, Math.min(1, baseOpacity * fadeAlpha)),
    progress: interp(eEnter, (k) => k.progress),
  };
}
