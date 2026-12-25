import { z } from "zod";

/**
 * Typed schemas giving Trimqa's AI Director 100% access to every feature of `hm21/pro_video_editor`:
 * - All 21 GPU VideoEffects (with beat triggers, fadeIn/Out, strength curves, and shape masks)
 * - All 20 GPU ClipTransitions (with direction and easing curves)
 * - ChromaKey (autoDetect / green / blue / custom color)
 * - Optical-flow stabilization, object tracking, reverse playback, frame blending, speed ramps, keyframes
 * - Multi-band AudioEqualizer, LUFS loudness ceiling, AudioDucking curve, audio track speed/ramps
 * - Visual Layer FX: AudioVisualizer (6 styles), Censor, Glass refraction, 8 BlendModes, 9 ShapeMasks
 * - Export quality presets (4K..480p), bitrate, CFR/max FPS, HDR->SDR tone mapping, moov streaming
 */

export const PRO_EFFECT_NAMES = [
  "glitch", "rgbSplit", "vhs", "tvStatic", "oldFilm", "pixelate", "pixelPulse",
  "strobe", "negativeFlash", "vignette", "blockGlitch", "filmGrain",
  "signalInterference", "crt", "shake", "zoomPulse", "mirror", "kaleidoscope",
  "splitScreen", "wave", "glow",
] as const;

export const PRO_TRANSITION_TYPES = [
  "dissolve", "fadeToBlack", "fadeToWhite", "slide", "push", "wipe",
  "zoomIn", "zoomOut", "spin", "whipPan", "blur", "glitch", "flash", "iris",
  "stretch", "lightLeak", "clockWipe", "diagonalWipe", "flip", "cube",
] as const;

export const PRO_SHAPE_TYPES = [
  "ellipse", "roundedRect", "heart", "star", "triangle",
  "diamond", "hexagon", "speechBubble", "custom",
] as const;

export const PRO_BLEND_MODES = [
  "normal", "multiply", "screen", "overlay", "softLight", "darken", "lighten", "add", "difference",
] as const;

export const PRO_VISUALIZER_STYLES = [
  "bars", "mirroredBars", "wave", "circularBars", "equalizerBlocks", "blob",
] as const;

export const ProEffectOpSchema = z.object({
  type: z.literal("proEffect"),
  effect: z.enum(PRO_EFFECT_NAMES),
  intensity: z.number().min(0).max(1).default(0.7),
  startSec: z.number().nonnegative().optional(),
  endSec: z.number().positive().optional(),
  fadeInSec: z.number().nonnegative().max(10).optional(),
  fadeOutSec: z.number().nonnegative().max(10).optional(),
  fireOnBeats: z.boolean().default(false).optional(),
  clearExisting: z.boolean().default(false).optional(),
  shapeMask: z.object({
    shape: z.enum(PRO_SHAPE_TYPES).default("ellipse"),
    inverted: z.boolean().default(false),
    softness: z.number().min(0).max(1).default(0.08),
  }).optional(),
  reason: z.string().optional(),
});

export const ProTransitionOpSchema = z.object({
  type: z.literal("proTransition"),
  transitionType: z.enum(PRO_TRANSITION_TYPES),
  durationSec: z.number().min(0.1).max(3.0).default(0.5),
  clipIndex: z.number().int().min(0).optional(),
  direction: z.enum(["left", "right", "up", "down", "topLeft", "bottomRight"]).optional(),
  curve: z.enum(["linear", "easeIn", "easeOut", "easeInOut", "bounce", "elastic"]).optional(),
  reason: z.string().optional(),
});

export const ProChromaKeyOpSchema = z.object({
  type: z.literal("proChromaKey"),
  preset: z.enum(["green", "blue", "white", "autoDetect", "custom", "off"]).default("autoDetect"),
  keyColorHex: z.string().regex(/^#[0-9A-Fa-f]{6}$/).optional(),
  similarity: z.number().min(0).max(1).default(0.35),
  smoothness: z.number().min(0).max(1).default(0.12),
  spill: z.number().min(0).max(1).default(0.5),
  backgroundHex: z.string().regex(/^#[0-9A-Fa-f]{6}$/).optional(),
  clipIndex: z.number().int().min(0).optional(),
  reason: z.string().optional(),
});

export const ProMotionAndSpeedOpSchema = z.object({
  type: z.literal("proMotionAndSpeed"),
  clipIndex: z.number().int().min(0).optional(),
  playbackSpeed: z.number().min(0.1).max(8).optional(),
  speedRampPreset: z.enum(["montage", "hero", "bullet", "flash_in", "flash_out", "none"]).optional(),
  reverseVideo: z.boolean().optional(),
  frameBlending: z.boolean().optional(),
  stabilizationStrength: z.number().min(0).max(1).optional(),
  trackSubject: z.boolean().optional(),
  keyframeZoomStart: z.number().min(1).max(3).optional(),
  keyframeZoomEnd: z.number().min(1).max(3).optional(),
  reason: z.string().optional(),
});

export const ProAudioMasterOpSchema = z.object({
  type: z.literal("proAudioMaster"),
  equalizerPreset: z.enum(["flat", "voice_clarity", "bass_boost", "warm_podcast", "bright_crisp"]).optional(),
  equalizerBands: z.array(z.object({
    filterType: z.enum(["lowShelf", "peak", "highShelf"]).default("peak"),
    frequencyHz: z.number().min(20).max(20000),
    gainDb: z.number().min(-24).max(24),
    q: z.number().min(0.1).max(10).default(1.0),
  })).max(10).optional(),
  maxLoudnessLufs: z.number().min(-30).max(-1).optional(),
  autoDuckUnderVoice: z.boolean().optional(),
  duckMinVolume: z.number().min(0.05).max(1).default(0.25).optional(),
  musicPlaybackSpeed: z.number().min(0.5).max(2.0).optional(),
  extractAudioOnly: z.boolean().optional(),
  reason: z.string().optional(),
});

export const ProLayerFxOpSchema = z.object({
  type: z.literal("proLayerFx"),
  kind: z.enum(["audioVisualizer", "censor", "glass", "shapeMask", "blendMode"]),
  visualizerStyle: z.enum(PRO_VISUALIZER_STYLES).optional(),
  censorMode: z.enum(["blur", "pixelate"]).optional(),
  shape: z.enum(PRO_SHAPE_TYPES).optional(),
  blendMode: z.enum(PRO_BLEND_MODES).optional(),
  colorHex: z.string().regex(/^#[0-9A-Fa-f]{6}$/).optional(),
  x: z.number().min(0).max(1).optional(),
  y: z.number().min(0).max(1).optional(),
  width: z.number().min(0.05).max(1).optional(),
  height: z.number().min(0.05).max(1).optional(),
  startSec: z.number().nonnegative().optional(),
  endSec: z.number().positive().optional(),
  intensity: z.number().min(0).max(1).optional(),
  inverted: z.boolean().optional(),
  reason: z.string().optional(),
});

export const ProExportConfigOpSchema = z.object({
  type: z.literal("proExportConfig"),
  qualityPreset: z.enum(["p4k", "p1440", "p1080", "p720", "p480"]).optional(),
  bitrateMbps: z.number().min(1).max(80).optional(),
  maxFrameRate: z.number().int().min(15).max(120).optional(),
  constantFrameRate: z.number().int().min(15).max(120).optional(),
  toneMapHdrToSdr: z.boolean().optional(),
  optimizeForStreaming: z.boolean().optional(),
  reason: z.string().optional(),
});

export const ProCompositionOpSchema = z.object({
  type: z.literal("proComposition"),
  layoutPreset: z.enum(["pip", "splitTopBottom", "splitLeftRight", "greenscreenOverlay", "custom"]).default("pip"),
  assetId: z.string().max(128).optional(),
  x: z.number().min(0).max(1).default(0.62).optional(),
  y: z.number().min(0).max(1).default(0.06).optional(),
  width: z.number().min(0.1).max(1).default(0.32).optional(),
  height: z.number().min(0.1).max(1).default(0.32).optional(),
  fit: z.enum(["cover", "contain"]).default("cover").optional(),
  opacity: z.number().min(0).max(1).default(1).optional(),
  blendMode: z.enum(PRO_BLEND_MODES).default("normal").optional(),
  shape: z.enum(PRO_SHAPE_TYPES).optional(),
  startSec: z.number().nonnegative().optional(),
  endSec: z.number().positive().optional(),
  clearExisting: z.boolean().default(false).optional(),
  reason: z.string().optional(),
});

export const ProUtilityOpSchema = z.object({
  type: z.literal("proUtility"),
  action: z.enum(["findLoopPoint", "splitAtTimestamp", "extractAudio", "trackObject"]),
  splitAtSec: z.number().positive().optional(),
  regionX: z.number().min(0).max(1).optional(),
  regionY: z.number().min(0).max(1).optional(),
  regionWidth: z.number().min(0.05).max(1).optional(),
  regionHeight: z.number().min(0.05).max(1).optional(),
  anchorSec: z.number().nonnegative().optional(),
  audioFormat: z.enum(["mp3", "m4a", "wav"]).optional(),
  reason: z.string().optional(),
});

export const ProEngineConfigSchema = z.object({
  effects: z.array(ProEffectOpSchema.omit({ type: true, reason: true })).max(30).optional(),
  transitions: z.array(ProTransitionOpSchema.omit({ type: true, reason: true })).max(20).optional(),
  chromaKey: ProChromaKeyOpSchema.omit({ type: true, reason: true }).optional(),
  motion: ProMotionAndSpeedOpSchema.omit({ type: true, reason: true }).optional(),
  audioMaster: ProAudioMasterOpSchema.omit({ type: true, reason: true }).optional(),
  layerFx: z.array(ProLayerFxOpSchema.omit({ type: true, reason: true })).max(20).optional(),
  composition: z.array(ProCompositionOpSchema.omit({ type: true, reason: true })).max(12).optional(),
  utilities: ProUtilityOpSchema.omit({ type: true, reason: true }).optional(),
  exportConfig: ProExportConfigOpSchema.omit({ type: true, reason: true }).optional(),
});

export type ProEffectOp = z.infer<typeof ProEffectOpSchema>;
export type ProTransitionOp = z.infer<typeof ProTransitionOpSchema>;
export type ProChromaKeyOp = z.infer<typeof ProChromaKeyOpSchema>;
export type ProMotionAndSpeedOp = z.infer<typeof ProMotionAndSpeedOpSchema>;
export type ProAudioMasterOp = z.infer<typeof ProAudioMasterOpSchema>;
export type ProLayerFxOp = z.infer<typeof ProLayerFxOpSchema>;
export type ProExportConfigOp = z.infer<typeof ProExportConfigOpSchema>;
export type ProCompositionOp = z.infer<typeof ProCompositionOpSchema>;
export type ProUtilityOp = z.infer<typeof ProUtilityOpSchema>;
export type ProEngineConfig = z.infer<typeof ProEngineConfigSchema>;
