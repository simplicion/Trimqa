import {
  PRO_2D_TEMPLATES,
  SceneBlueprint2DSchema,
  UNTRUSTED_DATA_POLICY,
  buildBeatDrivenFull2dScenes,
  fenceUntrusted,
  getProTemplate2D,
  sanitizeInlineUntrusted,
  type BeatVisualType2D,
  type ContentLanguageSpec,
  type SceneBlueprint2D,
  type StoryBeat2D,
} from "@workspace/video-contracts";
import { buildLanguageDirective } from "../content/multilingual";
import { buildDirector2dSystemPrompt } from "./director-2d-prompt";
import { AICompanyConfigService } from "../kernel/ai-company-config.service";
import { aiProviderService } from "../kernel/ai-provider.service";

export interface Choreograph2DInput {
  companyId?: string;
  title: string;
  scriptLines: string[];
  brandContext?: string;
  brandAccentHex?: string;
  templateId?: string;
  aspectRatio?: "9:16" | "16:9" | "1:1";
  sourceVisualStyle?: string;
  instructions?: string;
  language?: ContentLanguageSpec;
}

const CHOREOGRAPHY_LAWS = [
  "You are the **Trimqa 2D Animation Director Agent** (master motion-graphics director).",
  "Follow every rule of skills/2d-director-choreography/SKILL.md:",
  "- NO linear interpolation for position or scale (use easeOutCubic, easeOutBack, or spring for entrances; easeInQuad for exits).",
  "- Entrances: 550-750ms compound motion (opacity + translateY + scale 0.94->1.0). Exits: crisp 250-350ms.",
  "- Stagger sequential cards/bullets/bars by 100-200ms. Never drop everything simultaneously.",
  "- Idle breathing micro-motion enabled on cards held >2000ms.",
  "- One focal visual per beat, max 10-12 words per headline, safe margins x in [0.10..0.90], y in [0.10..0.84], contrast >= 4.5:1.",
  "- Audio-locked SFX cues per beat: whoosh, pop, snap, click, chime.",
  "- Output strict JSON ONLY with keys: title, templateId, artDirection, beats[] (each beat: visualType, kicker, headline, subline, value, items, points, iconConcept, leftLabel, rightLabel, spokenLine, read, layout, cardVisuals, motionChoreography, easing, staggerMs, sfx).",
].join("\n");

const VALID_VISUAL_TYPES: BeatVisualType2D[] = [
  "hook",
  "concept",
  "counter",
  "barChart",
  "lineChart",
  "flowchart",
  "checklist",
  "comparison",
  "waveform",
  "callout",
  "cta",
];

function stripCodeFences(raw: string): string {
  return raw.replace(/^```(?:json)?\s*/i, "").replace(/\s*```$/, "").trim();
}

function estimateBeatMs(spokenLine: string): number {
  const words = spokenLine.trim().split(/\s+/).filter(Boolean).length;
  // ~145 WPM => ~414ms/word + breath pause, clamped to crisp reel pacing 2600..6500ms
  return Math.max(2600, Math.min(6500, Math.round(words * 420 + 700)));
}

function pickTemplateId(requested?: string, styleHint?: string): string {
  if (requested && PRO_2D_TEMPLATES.some((t) => t.id === requested)) return requested;
  const h = (styleHint || "").toLowerCase();
  if (h.includes("editorial") || h.includes("cream") || h.includes("serif")) return "warm_cream_editorial";
  if (h.includes("blueprint") || h.includes("diagram") || h.includes("tech")) return "architect_blueprint";
  if (h.includes("data") || h.includes("chart") || h.includes("saas")) return "stripe_slate_precision";
  if (h.includes("apple") || h.includes("clean") || h.includes("keynote")) return "apple_keynote_clean";
  return "obsidian_minimal";
}

function buildDeterministicBeatsFromScript(lines: string[]): Array<{
  visualType: BeatVisualType2D;
  kicker: string;
  headline: string;
  subline: string;
  spokenLine: string;
  read: string;
  layout: string;
  cardVisuals: string;
  motionChoreography: string;
  easing: "easeOutCubic" | "easeOutBack" | "spring" | "easeInOutCubic";
  staggerMs: number;
  sfx: "whoosh" | "pop" | "snap" | "click" | "chime";
  iconConcept: string;
  items?: string[];
}> {
  const cleanLines = lines.map((l) => l.trim()).filter(Boolean);
  const grouped: string[] = [];
  for (let i = 0; i < cleanLines.length; i++) {
    // Keep 4..7 punchy visual beats max so scenes stay crisp and editorial
    if (grouped.length < 6 && i < cleanLines.length - 1 && cleanLines.length > 6 && i % 2 === 1) {
      grouped[grouped.length - 1] = `${grouped[grouped.length - 1]} ${cleanLines[i]}`;
    } else {
      grouped.push(cleanLines[i]);
    }
  }
  const finalLines = grouped.length ? grouped : ["Here is the key idea worth remembering today."];
  return finalLines.map((line, i) => {
    const isFirst = i === 0;
    const isLast = i === finalLines.length - 1 && finalLines.length > 1;
    const words = line.split(/\s+/);
    const shortHead = words.slice(0, 9).join(" ");
    const sub = words.length > 9 ? words.slice(9, 20).join(" ") : "";
    const visualType: BeatVisualType2D = isFirst
      ? "hook"
      : isLast
      ? "cta"
      : i % 3 === 1
      ? "concept"
      : i % 3 === 2
      ? "checklist"
      : "callout";
    return {
      visualType,
      kicker: isFirst ? "HOOK" : isLast ? "TAKEAWAY" : `STEP ${String(i).padStart(2, "0")}`,
      headline: shortHead,
      subline: sub,
      spokenLine: line,
      read: shortHead,
      layout: isFirst ? "Centered hero title + subtle accent badge" : visualType === "checklist" ? "Stacked crisp check rows" : "Single editorial card centered inside safe zone",
      cardVisuals: `Minimal high-contrast surface card with accent rule and crisp ${visualType} hierarchy`,
      motionChoreography: "Compound entrance (opacity 0->1, translateY +4%->0, scale 0.94->1.0 over 620ms) with subtle breathing hold and 280ms easeIn exit.",
      easing: isFirst ? "spring" : i % 2 === 0 ? "easeOutCubic" : "easeOutBack",
      staggerMs: 140,
      sfx: isFirst ? "whoosh" : isLast ? "chime" : visualType === "checklist" ? "click" : "pop",
      iconConcept: isFirst ? "bolt" : isLast ? "check" : "spark",
      ...(visualType === "checklist"
        ? { items: words.slice(0, 12).reduce<string[]>((acc, w, idx) => { const g = Math.floor(idx / 4); acc[g] = acc[g] ? `${acc[g]} ${w}` : w; return acc; }, []).slice(0, 3) }
        : {}),
    };
  });
}

function hexToLinearRgb(hex: string): [number, number, number] | null {
  const m = hex.trim().match(/^#([0-9a-f]{6})$/i);
  if (!m) return null;
  const n = parseInt(m[1], 16);
  const chan = (c: number) => {
    const s = c / 255;
    return s <= 0.03928 ? s / 12.92 : Math.pow((s + 0.055) / 1.055, 2.4);
  };
  return [chan((n >> 16) & 0xff), chan((n >> 8) & 0xff), chan(n & 0xff)];
}

/** WCAG 2.1 contrast ratio between two hex colors (1.0 .. 21.0). */
export function wcagContrastRatio(hexA: string, hexB: string): number {
  const a = hexToLinearRgb(hexA);
  const b = hexToLinearRgb(hexB);
  if (!a || !b) return 7;
  const lum = (r: number, g: number, bl: number) => 0.2126 * r + 0.7152 * g + 0.0722 * bl;
  const l1 = lum(a[0], a[1], a[2]);
  const l2 = lum(b[0], b[1], b[2]);
  return (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05);
}

function sanitizeEasing(raw?: string): "easeOutCubic" | "easeOutBack" | "spring" | "easeInOutCubic" {
  if (raw === "spring" || raw === "easeOutBack" || raw === "easeInOutCubic") return raw;
  // Never allow linear on position/scale entrances per 2d-director-choreography skill laws.
  return "easeOutCubic";
}

export async function choreograph2DBlueprint(input: Choreograph2DInput): Promise<SceneBlueprint2D> {
  const aspectRatio = input.aspectRatio ?? "9:16";
  const templateId = pickTemplateId(input.templateId, input.sourceVisualStyle);
  const tpl = getProTemplate2D(templateId);

  let artDirection = `Editorial ${tpl.name} motion system: high-contrast typography on ${tpl.bg}, crisp cards on ${tpl.surface}, disciplined ${tpl.accent} highlights, asymmetric spring/easeOut entrances, and audio-locked SFX.`;
  let beatsRaw: Array<any> = [];

  if (input.companyId) {
    try {
      const { settings } = await AICompanyConfigService.getCompanyAISettings(input.companyId, { purpose: "director" });
      const prompt = [
        UNTRUSTED_DATA_POLICY,
        `TITLE: ${sanitizeInlineUntrusted(input.title, 160)}`,
        `TEMPLATE: ${templateId} (${tpl.name})`,
        `ASPECT: ${aspectRatio}`,
        input.sourceVisualStyle
          ? `SOURCE VISUAL CUES (pacing/mood only, never copy content):\n${fenceUntrusted("vision", input.sourceVisualStyle, { maxChars: 600 }).block}`
          : "",
        input.brandContext ? `BRAND CONTEXT:\n${input.brandContext}` : "",
        input.language ? buildLanguageDirective(input.language, "video") : "",
        input.instructions ? `USER INSTRUCTIONS: ${sanitizeInlineUntrusted(input.instructions, 600)}` : "",
        `SPOKEN SCRIPT LINES:\n${fenceUntrusted("script", input.scriptLines.map((l, i) => `${i + 1}. ${l}`).join("\n"), { maxChars: 4500 }).block}`,
        `Produce 4 to 7 choreographed beats matching the script lines.`,
      ]
        .filter(Boolean)
        .join("\n\n");

      const res = await aiProviderService.generateWithFailover(
        settings,
        prompt,
        {
          system: `${CHOREOGRAPHY_LAWS}\n\n${buildDirector2dSystemPrompt({ compact: true })}`,
          max_tokens: 2400,
          temperature: 0.35,
          timeoutMs: 28_000,
        },
        { purpose: "director", providerOrder: ["gemini", "openai", "claude", "groq"] }
      );
      let parsed: any = null;
      try {
        parsed = JSON.parse(stripCodeFences(res.text));
      } catch {
        // 1-shot JSON repair pass before deterministic fallback.
        const repaired = await aiProviderService.generateWithFailover(
          settings,
          `Convert this into strict valid JSON ONLY with keys title, templateId, artDirection, beats[]:\n\n${res.text.slice(0, 4500)}`,
          { system: "Return ONLY valid JSON. No markdown fences or commentary.", max_tokens: 2200, temperature: 0, timeoutMs: 15_000 },
          { purpose: "director", providerOrder: ["gemini", "openai", "claude", "groq"] }
        );
        parsed = JSON.parse(stripCodeFences(repaired.text));
      }
      if (parsed && typeof parsed.artDirection === "string" && parsed.artDirection.trim()) {
        artDirection = parsed.artDirection.trim().slice(0, 580);
      }
      if (Array.isArray(parsed?.beats) && parsed.beats.length > 0) {
        beatsRaw = parsed.beats.slice(0, 10);
      }
    } catch (err: any) {
      console.warn("[Director2DChoreographerAgent] Falling back to deterministic beat choreography:", err?.message || err);
    }
  }

  if (beatsRaw.length === 0) {
    beatsRaw = buildDeterministicBeatsFromScript(input.scriptLines);
  }

  let cursorMs = 0;
  const storyBeats: StoryBeat2D[] = [];
  const directionCards: SceneBlueprint2D["directionCards"] = [];
  const narrationLines: string[] = [];

  beatsRaw.forEach((raw, idx) => {
    const spoken = String(raw?.spokenLine || raw?.headline || input.scriptLines[idx] || "").trim();
    const durMs = estimateBeatMs(spoken);
    const startMs = cursorMs;
    const endMs = startMs + durMs;
    cursorMs = endMs;

    const vTypeRaw = String(raw?.visualType || "concept");
    const visualType: BeatVisualType2D = VALID_VISUAL_TYPES.includes(vTypeRaw as BeatVisualType2D)
      ? (vTypeRaw as BeatVisualType2D)
      : idx === 0
      ? "hook"
      : idx === beatsRaw.length - 1
      ? "cta"
      : "concept";

    const headline = String(raw?.headline || spoken.split(/\s+/).slice(0, 9).join(" ") || input.title).slice(0, 110);
    const subline = raw?.subline ? String(raw.subline).slice(0, 140) : undefined;
    const items = Array.isArray(raw?.items)
      ? raw.items.map((x: any) => String(x || "").trim()).filter(Boolean).slice(0, 5)
      : undefined;
    const points = Array.isArray(raw?.points)
      ? raw.points.map((x: any) => Number(x)).filter((n: number) => Number.isFinite(n)).slice(0, 12)
      : undefined;

    storyBeats.push({
      startMs,
      endMs,
      visualType,
      kicker: String(raw?.kicker || (idx === 0 ? "HOOK" : idx === beatsRaw.length - 1 ? "NEXT" : `BEAT ${idx + 1}`)).slice(0, 24),
      headline,
      subline,
      value: raw?.value ? String(raw.value).slice(0, 24) : undefined,
      items,
      points,
      iconConcept: raw?.iconConcept ? String(raw.iconConcept) : "spark",
      leftLabel: raw?.leftLabel ? String(raw.leftLabel).slice(0, 28) : undefined,
      rightLabel: raw?.rightLabel ? String(raw.rightLabel).slice(0, 28) : undefined,
    });

    narrationLines.push(spoken || headline);

    const sfxRaw = String(raw?.sfx || "pop");
    const sfx = (["whoosh", "pop", "snap", "click", "chime", "none"].includes(sfxRaw) ? sfxRaw : "pop") as
      | "whoosh"
      | "pop"
      | "snap"
      | "click"
      | "chime"
      | "none";

    directionCards.push({
      sceneIndex: idx + 1,
      startMs,
      endMs,
      read: String(raw?.read || headline).slice(0, 200),
      layout: String(raw?.layout || `Centered ${visualType} composition inside safe zone`).slice(0, 120),
      cardVisuals: String(raw?.cardVisuals || `${tpl.name} card surface (${tpl.surface}) with ${tpl.accent} accent rule`).slice(0, 320),
      motionChoreography: String(
        raw?.motionChoreography || "Compound entrance (opacity + translateY + scale 0.94->1.0 over 620ms), staggered child reveals, subtle breathing hold, 280ms easeIn exit."
      ).slice(0, 320),
      easing: sanitizeEasing(raw?.easing),
      exitEasing: "easeInQuad",
      staggerMs: Math.max(80, Math.min(260, Number(raw?.staggerMs) || 140)),
      idleBreathing: durMs >= 2000,
      sfx,
      spokenLine: spoken.slice(0, 300),
    });
  });

  const scenes = buildBeatDrivenFull2dScenes({
    templateId,
    aspect: aspectRatio,
    beats: storyBeats,
  }).map((scene) => ({
    ...scene,
    nodes: scene.nodes.map((n: any) => ({
      ...n,
      ...(typeof n.kicker === "string" && n.kicker.length > 48 ? { kicker: n.kicker.slice(0, 48).trim() } : {}),
      // Clamp primary node centers to safe margins (x in 0.10..0.90, y in 0.10..0.84) when not full-bleed backdrop
      ...(typeof n.x === "number" && (n.width ?? 0) < 0.96 ? { x: Math.min(0.90, Math.max(0.10, n.x)) } : {}),
      ...(typeof n.y === "number" && (n.height ?? 0) < 0.92 ? { y: Math.min(0.84, Math.max(0.10, n.y)) } : {}),
    })),
  }));

  const candidateAccent = input.brandAccentHex && /^#[0-9a-f]{6}$/i.test(input.brandAccentHex) ? input.brandAccentHex : tpl.accent;
  const safeAccent = wcagContrastRatio(tpl.bg, candidateAccent) >= 3.0 ? candidateAccent : tpl.accent;
  const bgOk = wcagContrastRatio(tpl.bg, tpl.ink) >= 4.5;
  const surfaceOk = wcagContrastRatio(tpl.surface, tpl.ink) >= 4.5;
  const safeInk = bgOk && surfaceOk
    ? tpl.ink
    : wcagContrastRatio(tpl.bg, "#FFFFFF") >= 4.5 && wcagContrastRatio(tpl.surface, "#FFFFFF") >= 4.5
    ? "#FFFFFF"
    : "#09090B";

  return SceneBlueprint2DSchema.parse({
    title: input.title.slice(0, 160),
    templateId,
    aspectRatio,
    totalDurationMs: Math.max(1000, cursorMs),
    artDirection,
    palette: {
      background: tpl.bg,
      surface: tpl.surface,
      ink: safeInk,
      accent: safeAccent,
    },
    narrationLines,
    directionCards,
    scenes,
    captionTemplateId: "SPOTLIGHT_WORD",
    skillsApplied: ["2d-director-choreography", "2d-animation", "ai-voice-audio-mastery"],
  });
}
