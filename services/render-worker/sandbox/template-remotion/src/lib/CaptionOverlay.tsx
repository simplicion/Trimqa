import React from 'react';
import { interpolate, spring, useCurrentFrame, useVideoConfig } from 'remotion';
import {
  AUTO_EMOJI_MAP,
  MONEY_EMPHASIS_WORDS,
  WARNING_EMPHASIS_WORDS,
  resolveCaptionTemplate,
  type SandboxCaptionTemplate,
} from './captionTemplates';

export interface CaptionWordItem {
  word: string;
  start?: number;   // seconds
  end?: number;     // seconds
  startMs?: number; // milliseconds (optional alt input)
  endMs?: number;   // milliseconds (optional alt input)
  highlight?: boolean;
  color?: string;
}

export interface CaptionSegmentItem {
  id?: string;
  start?: number;
  end?: number;
  startMs?: number;
  endMs?: number;
  text: string;
  language?: string;
  speaker?: string;
  words?: CaptionWordItem[];
}

export interface CaptionOverlayOverrides {
  colors?: Partial<Record<'text' | 'active' | 'stroke' | 'background' | 'emphasis', string>>;
  sizePx?: number;
  position?: 'lower-third' | 'center' | 'upper-third' | 'custom' | { preset?: string; x?: number; y?: number };
  x?: number;
  y?: number;
  textCase?: 'none' | 'upper' | 'title';
  case?: 'none' | 'upper' | 'title';
  maxWords?: number;
  maxLines?: number;
  motionIntensity?: number;
  fontFamily?: string;
  fontWeight?: number;
  letterSpacingEm?: number;
  lineHeight?: number;
  strokeWidthPx?: number;
  bgOpacity?: number;
  backgroundOpacity?: number;
  align?: 'start' | 'center' | 'end';
  alignment?: 'start' | 'center' | 'end';
  underline?: boolean;
  safeZone?: 'shorts' | 'reels' | 'tiktok' | 'none';
  faceAvoid?: boolean;
  autoEmoji?: boolean;
  keywordEmphasis?: boolean;
}

export interface CaptionOverlayProps {
  /** Word-level transcript (`captions.json` format: `[{ word, start, end }]`) OR pre-grouped segments. */
  words?: CaptionWordItem[];
  segments?: CaptionSegmentItem[];
  /** Optional secondary translated track rendered cleanly above/below primary captions. */
  secondarySegments?: CaptionSegmentItem[];
  /** Any of the 52 CAPTION_TEMPLATES_52 ids or legacy alias (e.g. IMPACT_BOLD, MUMBAI_STUDIO, SPOTLIGHT_WORD). */
  templateId?: string;
  overrides?: CaptionOverlayOverrides;
  /** Optional visual face boxes (`[{ x, y, w, h }]` normalized 0..1) for automatic face-avoidance placement. */
  faceBoxes?: Array<{ tMs?: number; x: number; y: number; w: number; h: number }>;
}

function clamp01(v: number): number {
  return Math.max(0, Math.min(1, v));
}

function normSec(sec: unknown, ms: unknown, fallback: number): number {
  if (typeof sec === 'number' && Number.isFinite(sec)) return sec;
  if (typeof ms === 'number' && Number.isFinite(ms)) return ms / 1000;
  return fallback;
}

function bareWord(w: string): string {
  return w.toLowerCase().replace(/[^\p{L}\p{M}\p{N}%$₹€£]/gu, '');
}

function applyCase(text: string, mode?: string): string {
  if (mode === 'upper') return text.toUpperCase();
  if (mode === 'title') {
    return text.replace(/\b\p{L}/gu, (c) => c.toUpperCase());
  }
  return text;
}

function detectScript(text: string): string {
  if (/[\u0900-\u097F]/.test(text)) return 'devanagari';
  if (/[\u0980-\u09FF]/.test(text)) return 'bengali';
  if (/[\u0B80-\u0BFF]/.test(text)) return 'tamil';
  if (/[\u0C00-\u0C7F]/.test(text)) return 'telugu';
  if (/[\u0A80-\u0AFF]/.test(text)) return 'gujarati';
  if (/[\u0A00-\u0A7F]/.test(text)) return 'gurmukhi';
  if (/[\u0C80-\u0CFF]/.test(text)) return 'kannada';
  if (/[\u0D00-\u0D7F]/.test(text)) return 'malayalam';
  if (/[\u0B00-\u0B7F]/.test(text)) return 'odia';
  if (/[\u0600-\u06FF\u0750-\u077F]/.test(text)) return 'arabic';
  if (/[\u0E00-\u0E7F]/.test(text)) return 'thai';
  if (/[\u4E00-\u9FFF]/.test(text)) return 'cjkSc';
  if (/[\u3040-\u30FF]/.test(text)) return 'cjkJp';
  if (/[\uAC00-\uD7AF]/.test(text)) return 'cjkKr';
  return 'latin';
}

const DEFAULT_SCRIPT_FONTS: Record<string, string> = {
  latin: 'Inter',
  devanagari: 'Noto Sans Devanagari',
  bengali: 'Noto Sans Bengali',
  tamil: 'Noto Sans Tamil',
  telugu: 'Noto Sans Telugu',
  gujarati: 'Noto Sans Gujarati',
  gurmukhi: 'Noto Sans Gurmukhi',
  kannada: 'Noto Sans Kannada',
  malayalam: 'Noto Sans Malayalam',
  odia: 'Noto Sans Oriya',
  arabic: 'Noto Sans Arabic',
  thai: 'Noto Sans Thai',
  cjkSc: 'Noto Sans SC',
  cjkJp: 'Noto Sans JP',
  cjkKr: 'Noto Sans KR',
};

function hexWithAlpha(hex: string, alpha: number): string {
  const clean = hex.replace('#', '').slice(0, 6);
  if (clean.length !== 6) return hex;
  const r = parseInt(clean.slice(0, 2), 16);
  const g = parseInt(clean.slice(2, 4), 16);
  const b = parseInt(clean.slice(4, 6), 16);
  return `rgba(${r}, ${g}, ${b}, ${clamp01(alpha).toFixed(3)})`;
}

function detectKeywordColorAndEmoji(
  words: CaptionWordItem[],
  emphasisColor: string,
  posColor: string,
  negColor: string,
  allowEmphasis: boolean,
  allowEmoji: boolean
): { emphasisIdx: number; emphasisHex: string; emoji: string | null } {
  let emphasisIdx = -1;
  let emphasisHex = emphasisColor;
  let emoji: string | null = null;

  for (let i = 0; i < words.length; i++) {
    const clean = bareWord(words[i].word);
    if (!clean) continue;
    if (allowEmoji && !emoji && AUTO_EMOJI_MAP[clean]) {
      emoji = AUTO_EMOJI_MAP[clean];
    }
    if (allowEmphasis && emphasisIdx === -1) {
      if (MONEY_EMPHASIS_WORDS.has(clean) || /[₹$€£%]/.test(words[i].word)) {
        emphasisIdx = i;
        emphasisHex = posColor;
      } else if (WARNING_EMPHASIS_WORDS.has(clean)) {
        emphasisIdx = i;
        emphasisHex = negColor;
      } else if (words[i].highlight) {
        emphasisIdx = i;
        emphasisHex = emphasisColor;
      }
    }
  }
  return { emphasisIdx, emphasisHex, emoji };
}

export function groupWordsIntoSegments(
  rawWords: CaptionWordItem[],
  maxWords = 4,
  pauseBreakSec = 0.45,
  maxDurSec = 3.2
): Array<{ id?: string; start: number; end: number; text: string; language?: string; speaker?: string; words: Array<CaptionWordItem & { start: number; end: number }> }> {
  if (!Array.isArray(rawWords) || rawWords.length === 0) return [];
  const cap = Math.max(1, Math.min(8, maxWords));
  const words = rawWords.map((w, idx) => {
    const s = normSec(w.start, w.startMs, idx * 0.25);
    const e = Math.max(s + 0.08, normSec(w.end, w.endMs, s + 0.25));
    return { ...w, word: String(w.word || (w as any).text || ''), start: s, end: e };
  });
  const groups: Array<{ id?: string; start: number; end: number; text: string; language?: string; speaker?: string; words: Array<CaptionWordItem & { start: number; end: number }> }> = [];
  let bucket: Array<CaptionWordItem & { start: number; end: number }> = [];

  for (let i = 0; i < words.length; i++) {
    const w = words[i];
    if (!w.word.trim()) continue;
    const prev = bucket[bucket.length - 1];
    const pauseGap = prev ? w.start - prev.end : 0;
    const spanSec = bucket.length > 0 ? w.end - bucket[0].start : 0;
    const endsSentence = prev ? /[.!?।]$/.test(prev.word.trim()) : false;
    if (bucket.length > 0 && (bucket.length >= cap || pauseGap > pauseBreakSec || spanSec > maxDurSec || endsSentence)) {
      groups.push({
        start: bucket[0].start,
        end: bucket[bucket.length - 1].end,
        text: bucket.map((x) => x.word).join(' '),
        words: bucket,
      });
      bucket = [];
    }
    bucket.push(w);
  }
  if (bucket.length > 0) {
    groups.push({
      start: bucket[0].start,
      end: bucket[bucket.length - 1].end,
      text: bucket.map((x) => x.word).join(' '),
      words: bucket,
    });
  }
  return groups;
}

/**
 * Deterministic 52-Template Caption V2 Remotion Renderer.
 * Fast CPU compositing (zero CSS filter blur / backdropFilter stalls).
 */
export const CaptionOverlay: React.FC<CaptionOverlayProps> = ({
  words,
  segments,
  secondarySegments,
  templateId = 'FOUNDER_PUNCH',
  overrides,
  faceBoxes,
}) => {
  const frame = useCurrentFrame();
  const { fps, width } = useVideoConfig();
  const tSec = frame / fps;
  const tpl: SandboxCaptionTemplate = resolveCaptionTemplate(templateId);
  const v2 = tpl.styleV2 || {};
  const typo = v2.typography || {};
  const paint = v2.paint || {};
  const layout = v2.layout || {};
  const motion = v2.motion || {};
  const grouping = v2.grouping || {};
  const wordsCfg = v2.words || {};
  const emphasisCfg = v2.emphasis || {};

  const maxWords = overrides?.maxWords ?? (grouping.mode === 'word' ? 1 : (grouping.maxWords ?? 4));
  const pauseBreakSec = Math.max(0.15, (grouping.pauseBreakMs ?? 450) / 1000);
  const maxDurSec = Math.max(0.6, (grouping.maxDurationMs ?? 3200) / 1000);

  const activeSegments = React.useMemo(() => {
    if (Array.isArray(segments) && segments.length > 0) {
      return segments.map((s, sIdx) => {
        const start = normSec(s.start, s.startMs, sIdx * 1.0);
        const end = Math.max(start + 0.12, normSec(s.end, s.endMs, start + 1.0));
        const normWords = Array.isArray(s.words)
          ? s.words.map((w, wIdx) => {
              const ws = normSec(w.start, w.startMs, start + wIdx * 0.25);
              const we = Math.max(ws + 0.06, normSec(w.end, w.endMs, ws + 0.25));
              return { ...w, word: String(w.word || (w as any).text || ''), start: ws, end: we };
            })
          : undefined;
        return { ...s, start, end, words: normWords };
      });
    }
    return groupWordsIntoSegments(words || [], maxWords, pauseBreakSec, maxDurSec);
  }, [segments, words, maxWords, pauseBreakSec, maxDurSec]);

  const normalizedSecondary = React.useMemo(() => {
    if (!Array.isArray(secondarySegments)) return [];
    return secondarySegments.map((s, idx) => {
      const start = normSec(s.start, s.startMs, idx * 1.0);
      const end = Math.max(start + 0.12, normSec(s.end, s.endMs, start + 1.0));
      return { ...s, start, end };
    });
  }, [secondarySegments]);

  const current = activeSegments.find((s) => tSec >= s.start && tSec <= s.end + 0.08);
  const secondary = normalizedSecondary.find((s) => tSec >= s.start && tSec <= s.end + 0.08);

  if (!current && !secondary) return null;

  const sf = width / 1080;
  const sampleText = current?.text || secondary?.text || '';
  const detectedScript = detectScript(sampleText);
  const scriptFont = typo.fonts?.[detectedScript] || DEFAULT_SCRIPT_FONTS[detectedScript] || 'Noto Sans';
  const latinFallback = overrides?.fontFamily || typo.fonts?.latin || 'Inter';
  const primaryFont = detectedScript === 'latin' ? latinFallback : scriptFont;
  const fontFamily = `'${primaryFont}', '${latinFallback}', 'Noto Sans Devanagari', 'Noto Sans', sans-serif`;

  const fontWeight = overrides?.fontWeight ?? typo.weight ?? 800;
  const fontSize = (overrides?.sizePx ?? typo.sizePx ?? 64) * sf;
  const lineHeight = overrides?.lineHeight ?? typo.lineHeight ?? 1.15;
  const letterSpacingEm = overrides?.letterSpacingEm ?? typo.letterSpacingEm ?? 0;
  const textCase = overrides?.textCase ?? overrides?.case ?? typo.case ?? 'none';

  const isGradientFill = !overrides?.colors?.text && paint.fill?.type === 'gradient' && paint.fill.top && paint.fill.bottom;
  const textColor =
    overrides?.colors?.text ||
    (paint.fill?.type === 'solid' ? paint.fill.color : paint.fill?.top) ||
    '#FFFFFF';

  const activeWordAnim = motion.activeWord?.type || 'scale-spring';
  const activeColor =
    overrides?.colors?.active ||
    wordsCfg.active?.color ||
    wordsCfg.active?.background?.color ||
    (activeWordAnim === 'none' ? textColor : (emphasisCfg.colors?.emphasis || '#FFE600'));
  const emphasisColor =
    overrides?.colors?.emphasis || emphasisCfg.colors?.emphasis || '#22C55E';

  const strokeColor = overrides?.colors?.stroke || paint.strokes?.[0]?.color || '#000000';
  const strokeWidthPx = (overrides?.strokeWidthPx ?? paint.strokes?.[0]?.widthPx ?? 0) * sf;
  const outerStroke = paint.strokes?.[1];

  const bgSpec = paint.background || { mode: 'none', color: '#000000', opacity: 0.75, paddingPx: 14, radiusPx: 14 };
  const bgMode = overrides?.colors?.background && bgSpec.mode === 'none' ? 'pill' : bgSpec.mode;
  const bgColor = overrides?.colors?.background || bgSpec.color || '#000000';
  const bgOpacity = overrides?.bgOpacity ?? overrides?.backgroundOpacity ?? bgSpec.opacity ?? 0.82;
  const bgPad = (bgSpec.paddingPx ?? 14) * sf;
  const bgRadius = (bgSpec.radiusPx ?? 14) * sf;

  const rawPos = overrides?.position;
  const posPreset =
    typeof rawPos === 'string'
      ? rawPos
      : rawPos && typeof rawPos === 'object'
        ? (rawPos.preset || 'lower-third')
        : (layout.position || 'lower-third');
  const posObjX = rawPos && typeof rawPos === 'object' ? rawPos.x : undefined;
  const posObjY = rawPos && typeof rawPos === 'object' ? rawPos.y : undefined;
  const customY = typeof overrides?.y === 'number' ? overrides.y : posObjY;
  const customX = typeof overrides?.x === 'number' ? overrides.x : posObjX;

  let anchorY =
    posPreset === 'custom' && typeof customY === 'number'
      ? customY
      : posPreset === 'center'
        ? 0.5
        : posPreset === 'upper-third'
          ? 0.28
          : (layout.y ?? 0.68);
  const anchorX = posPreset === 'custom' && typeof customX === 'number' ? customX : 0.5;

  const safeZone = overrides?.safeZone || layout.safeZone || 'shorts';
  const minY = safeZone === 'none' ? 0.08 : 0.14;
  const maxY = safeZone === 'none' ? 0.92 : 0.78;
  const allowFaceAvoid = overrides?.faceAvoid !== false && layout.faceAvoid !== false;

  if (allowFaceAvoid && Array.isArray(faceBoxes) && faceBoxes.length > 0 && posPreset !== 'custom') {
    const tMs = Math.round(tSec * 1000);
    const hitFace = faceBoxes.find((f) => f.tMs == null || Math.abs(f.tMs - tMs) <= 600);
    if (hitFace && Math.abs(hitFace.y - anchorY) < 0.16) {
      anchorY = hitFace.y < 0.5 ? Math.min(maxY, 0.74) : Math.max(minY, 0.24);
    }
  }
  anchorY = Math.max(minY, Math.min(maxY, anchorY));

  const align = overrides?.align || overrides?.alignment || layout.align || 'center';
  const justify = align === 'start' ? 'flex-start' : align === 'end' ? 'flex-end' : 'center';

  const intensity = Math.max(0, Math.min(2, overrides?.motionIntensity ?? motion.intensity ?? 1.0));
  const enterFrames = Math.max(1, Math.round(((motion.groupEnter?.durationMs ?? 220) / 1000) * fps));
  const localFrame = current ? Math.max(0, Math.round((tSec - current.start) * fps)) : 0;
  const enterType = motion.groupEnter?.type || 'spring-pop';
  const enterSpr = spring({
    frame: localFrame,
    fps,
    config: { damping: 16, stiffness: 280, mass: 0.7 },
  });
  const enterProgress =
    intensity <= 0.01
      ? 1
      : enterType === 'fade' || enterType === 'mask-wipe' || enterType === 'slide-up' || enterType === 'typewriter' || enterType === 'blur-in'
        ? interpolate(localFrame, [0, enterFrames], [0, 1], { extrapolateRight: 'clamp' })
        : enterSpr;

  const groupScale =
    intensity <= 0.01
      ? 1
      : enterType === 'spring-pop' || enterType === 'pop'
        ? 1 - (0.08 * intensity) * (1 - enterProgress)
        : enterType === 'scale-down-in'
          ? 1 + (0.12 * intensity) * (1 - enterProgress)
          : 1;
  const groupDy =
    intensity <= 0.01
      ? 0
      : enterType === 'slide-up'
        ? (1 - enterProgress) * 24 * sf * intensity
        : enterType === 'slide-down'
          ? -(1 - enterProgress) * 24 * sf * intensity
          : 0;
  const groupOpacity =
    enterType === 'none' || intensity <= 0.01 ? 1 : Math.max(0.15, Math.min(1, enterProgress * 1.4));

  const allowEmphasis = (overrides?.keywordEmphasis ?? true) && emphasisCfg.policy !== 'none';
  const allowEmoji = (overrides?.autoEmoji ?? Boolean(emphasisCfg.emoji)) && emphasisCfg.policy !== 'none';

  const segWords: Array<CaptionWordItem & { start: number; end: number }> =
    current?.words && current.words.length > 0
      ? current.words.map((w, idx) => {
          const ws = normSec(w.start, w.startMs, (current?.start || tSec) + idx * 0.25);
          const we = Math.max(ws + 0.06, normSec(w.end, w.endMs, ws + 0.25));
          return { ...w, start: ws, end: we };
        })
      : (current?.text || '')
          .split(/\s+/)
          .filter(Boolean)
          .map((w, idx, arr) => {
            const cStart = current?.start ?? tSec;
            const cEnd = current?.end ?? (tSec + 1.0);
            const span = Math.max(0.2, cEnd - cStart);
            const step = span / Math.max(1, arr.length);
            return { word: w, start: cStart + idx * step, end: cStart + (idx + 1) * step };
          });

  const { emphasisIdx, emphasisHex, emoji } = detectKeywordColorAndEmoji(
    segWords,
    emphasisColor,
    emphasisCfg.colors?.positive || '#22C55E',
    emphasisCfg.colors?.negative || '#EF4444',
    allowEmphasis,
    allowEmoji
  );

  const shadowParts: string[] = [];
  if (outerStroke?.color && (outerStroke.widthPx || 0) > 0) {
    const r = Math.max(2, Math.round((outerStroke.widthPx || 6) * sf * 0.55));
    shadowParts.push(
      `-${r}px -${r}px 0 ${outerStroke.color}`,
      `${r}px -${r}px 0 ${outerStroke.color}`,
      `-${r}px ${r}px 0 ${outerStroke.color}`,
      `${r}px ${r}px 0 ${outerStroke.color}`
    );
  }
  if (paint.glow?.color) {
    shadowParts.push(`0 0 ${Math.round(Math.min(12, paint.glow.blurPx || 8) * sf)}px ${paint.glow.color}`);
  }
  if (strokeWidthPx > 0) {
    shadowParts.push(`0 ${Math.max(2, Math.round(3 * sf))}px ${Math.round(8 * sf)}px rgba(0,0,0,0.65)`);
  } else if (paint.shadow) {
    shadowParts.push(
      `${Math.round((paint.shadow.xPx || 0) * sf)}px ${Math.round((paint.shadow.yPx || 4) * sf)}px ${Math.round((paint.shadow.blurPx || 6) * sf)}px ${paint.shadow.color || 'rgba(0,0,0,0.7)'}`
    );
  }
  const textShadowStyle = shadowParts.length > 0 ? shadowParts.join(', ') : undefined;

  const restingOpacity = wordsCfg.resting?.opacity ?? 1.0;
  const restingColor = wordsCfg.resting?.color;
  const spokenColor = wordsCfg.spoken?.color;

  // Dynamic placement for secondary translated captions so they stay inside safe zones and never overlap primary lines
  const secondaryTopPct = (anchorY > maxY - 0.14 ? Math.max(minY, anchorY - 0.12) : Math.min(maxY, anchorY + 0.11)) * 100;
  const secScript = secondary ? detectScript(secondary.text) : 'latin';
  const secFont = DEFAULT_SCRIPT_FONTS[secScript] || 'Noto Sans';

  return (
    <div style={{ position: 'absolute', inset: 0, pointerEvents: 'none', fontFamily }}>
      {current && (
        <div
          style={{
            position: 'absolute',
            left: `${anchorX * 100}%`,
            top: `${anchorY * 100}%`,
            width: `${Math.round((layout.maxWidthFraction || 0.86) * 100)}%`,
            transform: `translate(-50%, calc(-50% + ${groupDy}px)) scale(${groupScale})`,
            opacity: groupOpacity,
            display: 'flex',
            flexDirection: 'column',
            alignItems: align === 'start' ? 'flex-start' : align === 'end' ? 'flex-end' : 'center',
          }}
        >
          <div
            style={{
              display: 'inline-flex',
              flexWrap: 'wrap',
              justifyContent: justify,
              alignItems: 'center',
              gap: `${Math.round(fontSize * 0.24)}px ${Math.round(fontSize * 0.26)}px`,
              padding: bgMode !== 'none' ? `${bgPad * 0.72}px ${bgPad * 1.15}px` : undefined,
              borderRadius: bgMode !== 'none' ? `${bgRadius}px` : undefined,
              backgroundColor: bgMode === 'pill' || bgMode === 'line' ? hexWithAlpha(bgColor, bgOpacity) : undefined,
              border: bgMode === 'pill' && bgOpacity < 0.78 ? '1.5px solid rgba(255,255,255,0.22)' : undefined,
            }}
          >
            {segWords.map((w, idx) => {
              const isActive = tSec >= w.start && tSec <= w.end;
              const isSpoken = tSec > w.end;
              const isUpcoming = tSec < w.start;
              const isEmphasis = idx === emphasisIdx;

              const wordOpacity =
                isUpcoming && enterType === 'typewriter'
                  ? 0
                  : isUpcoming
                    ? restingOpacity
                    : 1;

              const wScale =
                activeWordAnim === 'none'
                  ? (isEmphasis ? (wordsCfg.emphasis?.scale ?? 1.06) : 1.0)
                  : isActive
                    ? (wordsCfg.active?.scale ?? (activeWordAnim === 'scale-spring' || activeWordAnim === 'bounce' ? 1.1 : 1.04))
                    : isEmphasis
                      ? (wordsCfg.emphasis?.scale ?? 1.08)
                      : 1.0;

              let wordColor = w.color || (isUpcoming && restingColor ? restingColor : textColor);
              if ((isActive || (activeWordAnim === 'color-sweep' && isSpoken)) && activeWordAnim !== 'none') {
                wordColor = activeColor;
              } else if (isSpoken && spokenColor) {
                wordColor = spokenColor;
              } else if (isEmphasis) {
                wordColor = emphasisHex;
              }

              const showBox =
                activeWordAnim !== 'none' &&
                ((isActive && (activeWordAnim === 'box-slide' || bgMode === 'word' || Boolean(wordsCfg.active?.background?.color))) || false);
              const boxBg =
                wordsCfg.active?.background?.color ||
                (activeWordAnim === 'box-slide' ? activeColor : undefined);

              const showUnderline =
                Boolean(overrides?.underline) || (isActive && activeWordAnim === 'underline-grow');

              const wScript = detectScript(w.word);
              const wFontFamily =
                wScript === 'latin'
                  ? fontFamily
                  : `'${typo.fonts?.[wScript] || DEFAULT_SCRIPT_FONTS[wScript] || 'Noto Sans'}', ${fontFamily}`;

              const hexLum = (hex: string) => {
                const h = hex.replace('#', '');
                if (h.length < 6) return 0;
                const r = parseInt(h.slice(0, 2), 16) / 255;
                const g = parseInt(h.slice(2, 4), 16) / 255;
                const b = parseInt(h.slice(4, 6), 16) / 255;
                return 0.2126 * r + 0.7152 * g + 0.0722 * b;
              };
              const boxTextColor = showBox && boxBg
                ? (hexLum(boxBg) > 0.55 ? '#111111' : '#FFFFFF')
                : wordColor;

              return (
                <span
                  key={`${idx}_${w.word}`}
                  style={{
                    display: 'inline-block',
                    opacity: wordOpacity,
                    fontFamily: wFontFamily,
                    fontWeight,
                    fontSize: `${fontSize}px`,
                    lineHeight,
                    letterSpacing: `${letterSpacingEm}em`,
                    color: boxTextColor,
                    ...(isGradientFill && !showBox && !isActive && !isEmphasis
                      ? {
                          backgroundImage: `linear-gradient(180deg, ${paint.fill!.top} 0%, ${paint.fill!.bottom} 100%)`,
                          WebkitBackgroundClip: 'text',
                          WebkitTextFillColor: 'transparent',
                        }
                      : {}),
                    WebkitTextStroke:
                      strokeWidthPx > 0 ? `${Math.max(1, strokeWidthPx)}px ${strokeColor}` : undefined,
                    paintOrder: 'stroke fill',
                    textShadow: textShadowStyle,
                    textDecoration: showUnderline ? 'underline' : undefined,
                    backgroundColor: showBox && boxBg ? hexWithAlpha(boxBg, 0.94) : undefined,
                    padding: showBox && boxBg ? `${Math.round(4 * sf)}px ${Math.round(12 * sf)}px` : undefined,
                    borderRadius: showBox && boxBg ? `${Math.round(10 * sf)}px` : undefined,
                    transform: `scale(${wScale})`,
                    transformOrigin: 'center center',
                  }}
                >
                  {applyCase(w.word, textCase)}
                  {idx === segWords.length - 1 && emoji ? ` ${emoji}` : ''}
                </span>
              );
            })}
          </div>
        </div>
      )}

      {secondary && (
        <div
          style={{
            position: 'absolute',
            left: '50%',
            top: `${secondaryTopPct}%`,
            width: '84%',
            transform: 'translate(-50%, -50%)',
            textAlign: 'center',
          }}
        >
          <span
            style={{
              display: 'inline-block',
              fontFamily: `'${secFont}', 'Inter', 'Noto Sans Devanagari', 'Noto Sans', sans-serif`,
              fontWeight: 600,
              fontSize: `${Math.round(fontSize * 0.56)}px`,
              lineHeight: 1.25,
              color: '#F4F4F5',
              backgroundColor: 'rgba(9, 9, 11, 0.78)',
              padding: `${Math.round(6 * sf)}px ${Math.round(14 * sf)}px`,
              borderRadius: `${Math.round(10 * sf)}px`,
            }}
          >
            {secondary.text}
          </span>
        </div>
      )}
    </div>
  );
};
