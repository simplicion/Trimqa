/**
 * PeakCut-inspired windowed highlight ranker (MIT pattern inspired by haziqahmedqasmi/PeakCut).
 * Zero Python/sherpa-onnx/heavy runtime dependencies: pure TypeScript windowed candidate
 * segmentation + deterministic viral rubric scoring + optional injected LLM ranker with
 * strict Zod validation and automatic graceful fallback.
 */
import { z } from "zod";

export interface TimedWord {
  word: string;
  startSeconds: number;
  endSeconds: number;
  isEmphasis?: boolean;
  emphasisScore?: number;
}

export interface ClipCandidateWindow {
  index: number;
  startSec: number;
  endSec: number;
  durationSec: number;
  text: string;
  hookText: string;
  wordsPerSec: number;
  emphasisCount: number;
}

export interface PeakRubricScores {
  hookDensity: number;
  standaloneCompleteness: number;
  emotionalArc: number;
  quotability: number;
  pacing: number;
  infoDensity: number;
}

export interface RankedViralClip {
  startSec: number;
  endSec: number;
  durationSec: number;
  title: string;
  hookText: string;
  summary: string;
  reason: string;
  viralityScore: number;
  source: "llm" | "heuristic";
  rubric: PeakRubricScores;
}

export type LlmHighlightRankerFn = (prompt: string) => Promise<string>;

const LlmPickSchema = z.object({
  candidateIndex: z.number().int().min(0).optional(),
  startSec: z.number().min(0),
  endSec: z.number().positive(),
  title: z.string().min(2).max(120),
  hookText: z.string().min(2).max(200),
  summary: z.string().min(2).max(320),
  reason: z.string().max(240).optional(),
  viralityScore: z.number().min(0).max(100),
});

const LlmRankingResponseSchema = z.object({
  clips: z.array(LlmPickSchema).min(1).max(10),
});

const HOOK_CUE_RE = /\b(why|how|secret|mistake|never|always|stop|truth|here is|most people|nobody|actually|real reason|worst|best|free|warning|framework|blueprint|step)\b/i;
const NUMBER_CUE_RE = /\$|\b\d+%\b|\b\d+x\b|\b\d+\s*(?:days?|hours?|minutes?|years?|k|m|b|million|billion|thousand)\b/i;
const EMOTION_CUE_RE = /\b(shocking|insane|amazing|broken|failed|lost|won|love|hate|scared|crazy|surprising|massive|brutal|honest|regret|finally)\b/i;
const SENTENCE_END_RE = /[.?!]$/;

function clamp(n: number, min: number, max: number): number {
  return Math.max(min, Math.min(max, n));
}

function round1(n: number): number {
  return Math.round(n * 10) / 10;
}

function overlapsSignificantly(
  a: { startSec: number; endSec: number },
  b: { startSec: number; endSec: number },
  minGapSec = 3
): boolean {
  const overlap = Math.min(a.endSec, b.endSec) - Math.max(a.startSec, b.startSec);
  if (overlap > 0) {
    const shorter = Math.max(0.1, Math.min(a.endSec - a.startSec, b.endSec - b.startSec));
    return overlap / shorter > 0.2;
  }
  const gap = Math.max(a.startSec - b.endSec, b.startSec - a.endSec);
  return gap < minGapSec;
}

/**
 * Builds sentence-aligned candidate clip windows matching `targetDurationSec` (±35%).
 */
export function buildCandidateWindows(
  words: TimedWord[],
  totalDurationSec: number,
  targetDurationSec: number,
  maxCandidates = 18
): ClipCandidateWindow[] {
  if (totalDurationSec <= 0) return [];
  const effTarget = Math.max(3, Math.min(targetDurationSec, totalDurationSec));

  if (words.length === 0) {
    const windows: ClipCandidateWindow[] = [];
    const targetSlots = Math.max(1, Math.min(maxCandidates, Math.floor(totalDurationSec / Math.max(1, effTarget))));
    const gap = Math.min(4, Math.max(0.5, (totalDurationSec - effTarget * targetSlots) / Math.max(1, targetSlots)));
    const step = Math.max(effTarget + 0.5, Math.min(totalDurationSec, effTarget + gap));
    for (let s = 0; s + Math.min(3, totalDurationSec) <= totalDurationSec && windows.length < maxCandidates; s += step) {
      const startSec = round1(s);
      const endSec = round1(Math.min(totalDurationSec, s + effTarget));
      if (endSec - startSec < Math.min(3, totalDurationSec)) continue;
      windows.push({
        index: windows.length,
        startSec,
        endSec,
        durationSec: round1(endSec - startSec),
        text: "",
        hookText: `Highlight Part ${windows.length + 1}`,
        wordsPerSec: 0,
        emphasisCount: 0,
      });
    }
    return windows;
  }

  // Identify natural sentence/pause anchors where a standalone clip can begin cleanly.
  const starts: number[] = [0];
  for (let i = 1; i < words.length; i++) {
    const prev = words[i - 1];
    const cur = words[i];
    const pause = cur.startSeconds - prev.endSeconds;
    if (SENTENCE_END_RE.test(prev.word.trim()) || pause >= 0.45) {
      starts.push(i);
    }
  }

  const minDur = Math.max(2.5, effTarget * 0.65);
  const maxDur = Math.max(minDur + 1, effTarget * 1.35);
  const rawWindows: ClipCandidateWindow[] = [];

  for (let sIdx = 0; sIdx < starts.length; sIdx++) {
    const startWordIdx = starts[sIdx];
    const startSec = round1(Math.max(0, words[startWordIdx].startSeconds - 0.15));
    if (startSec >= totalDurationSec - Math.min(2, effTarget)) break;

    let bestEndIdx = startWordIdx;
    let bestDist = Infinity;
    for (let eIdx = startWordIdx; eIdx < words.length; eIdx++) {
      const dur = words[eIdx].endSeconds - startSec;
      if (dur > maxDur && bestEndIdx > startWordIdx) break;
      const isCleanEnd = SENTENCE_END_RE.test(words[eIdx].word.trim()) || eIdx === words.length - 1;
      const dist = Math.abs(dur - effTarget) - (isCleanEnd ? 2.5 : 0);
      if (dur >= minDur && dist < bestDist) {
        bestDist = dist;
        bestEndIdx = eIdx;
      } else if (dur < minDur) {
        bestEndIdx = eIdx;
      }
    }

    const endSec = round1(Math.min(totalDurationSec, words[bestEndIdx].endSeconds + 0.25));
    const dur = round1(endSec - startSec);
    if (dur < 2.0) continue;

    // Avoid near-duplicate starts within 4 seconds of the last kept candidate.
    if (rawWindows.length > 0 && Math.abs(startSec - rawWindows[rawWindows.length - 1].startSec) < 4) {
      continue;
    }

    const slice = words.slice(startWordIdx, bestEndIdx + 1);
    const text = slice.map((w) => w.word).join(" ").trim();
    const hookText = slice.slice(0, 10).map((w) => w.word).join(" ").trim();
    rawWindows.push({
      index: rawWindows.length,
      startSec,
      endSec,
      durationSec: dur,
      text,
      hookText: hookText || `Highlight Part ${rawWindows.length + 1}`,
      wordsPerSec: dur > 0 ? round1(slice.length / dur) : 0,
      emphasisCount: slice.filter((w) => w.isEmphasis).length,
    });
  }

  // If transcript was sparse or too long, cap evenly at maxCandidates keeping high-density anchors.
  if (rawWindows.length <= maxCandidates) return rawWindows;
  const stride = rawWindows.length / maxCandidates;
  const sampled: ClipCandidateWindow[] = [];
  for (let i = 0; i < maxCandidates; i++) {
    const w = rawWindows[Math.min(rawWindows.length - 1, Math.floor(i * stride))];
    sampled.push({ ...w, index: i });
  }
  return sampled;
}

/**
 * Computes PeakCut-inspired 0–100 rubric scores for a candidate window.
 */
export function scoreCandidateWindow(w: ClipCandidateWindow): {
  score: number;
  rubric: PeakRubricScores;
  reason: string;
} {
  const opening = w.hookText;
  const full = w.text;

  const hookHits = (opening.match(HOOK_CUE_RE) ? 20 : 0) + (opening.includes("?") ? 14 : 0) + (NUMBER_CUE_RE.test(opening) ? 14 : 0);
  const hookDensity = clamp(50 + hookHits, 0, 100);

  const startsClean = w.text.length > 0 && !/^(and|but|so|or|because|then)\b/i.test(w.text.trim());
  const endsClean = w.text.length === 0 || SENTENCE_END_RE.test(w.text.trim());
  const standaloneCompleteness = clamp(52 + (startsClean ? 22 : 0) + (endsClean ? 24 : 0), 0, 100);

  const emotionMatches = (full.match(new RegExp(EMOTION_CUE_RE.source, "gi")) || []).length;
  const emotionalArc = clamp(48 + emotionMatches * 14 + (full.includes("!") ? 10 : 0) + Math.min(18, w.emphasisCount * 6), 0, 100);

  const hasPunchyQuote = /"[^"]+"|\b(always|never|only|best|worst|secret)\b/i.test(full);
  const quotability = clamp(52 + (hasPunchyQuote ? 24 : 0) + (full.includes("?") ? 12 : 0) + (NUMBER_CUE_RE.test(full) ? 12 : 0), 0, 100);

  const pacing =
    w.wordsPerSec === 0
      ? 68
      : w.wordsPerSec >= 2.0 && w.wordsPerSec <= 3.8
      ? 92
      : w.wordsPerSec >= 1.5 && w.wordsPerSec <= 4.5
      ? 78
      : 58;

  const uniqueWords = new Set(full.toLowerCase().split(/\s+/).filter((t) => t.length > 3)).size;
  const numCount = (full.match(new RegExp(NUMBER_CUE_RE.source, "gi")) || []).length;
  const infoDensity = clamp(48 + Math.min(30, uniqueWords * 1.4) + Math.min(22, numCount * 10), 0, 100);

  const weighted =
    hookDensity * 0.25 +
    standaloneCompleteness * 0.18 +
    emotionalArc * 0.17 +
    quotability * 0.14 +
    pacing * 0.14 +
    infoDensity * 0.12;

  const reasons: string[] = [];
  if (hookDensity >= 72) reasons.push("strong opening hook");
  if (infoDensity >= 72) reasons.push("specific numbers/facts");
  if (emotionalArc >= 72) reasons.push("high energy arc");
  if (standaloneCompleteness >= 90) reasons.push("complete standalone thought");
  if (pacing >= 90) reasons.push("crisp speaking pace");
  const reason = reasons.length > 0 ? reasons.join(" · ") : "balanced pacing and standalone value";

  return {
    score: Math.round(clamp(weighted, 55, 99)),
    rubric: {
      hookDensity: Math.round(hookDensity),
      standaloneCompleteness: Math.round(standaloneCompleteness),
      emotionalArc: Math.round(emotionalArc),
      quotability: Math.round(quotability),
      pacing: Math.round(pacing),
      infoDensity: Math.round(infoDensity),
    },
    reason,
  };
}

/**
 * Selects top non-overlapping clips using deterministic PeakCut rubric scoring.
 */
export function selectHeuristicViralClips(
  candidates: ClipCandidateWindow[],
  maxShorts: number,
  minGapSec = 3
): RankedViralClip[] {
  const scored = candidates
    .map((c) => {
      const s = scoreCandidateWindow(c);
      return { candidate: c, ...s };
    })
    .sort((a, b) => b.score - a.score);

  const picked: RankedViralClip[] = [];
  for (const item of scored) {
    if (picked.length >= maxShorts) break;
    if (picked.some((p) => overlapsSignificantly(p, item.candidate, minGapSec))) continue;

    const cleanHook = item.candidate.hookText.trim();
    const titleSnippet = cleanHook.length > 42 ? `${cleanHook.slice(0, 39).trim()}...` : cleanHook;
    picked.push({
      startSec: item.candidate.startSec,
      endSec: item.candidate.endSec,
      durationSec: item.candidate.durationSec,
      title: titleSnippet || `Highlight ${picked.length + 1}`,
      hookText: cleanHook || `Highlight Part ${picked.length + 1}`,
      summary: item.candidate.text
        ? `${item.candidate.text.slice(0, 140)}${item.candidate.text.length > 140 ? "..." : ""}`
        : `High-retention segment extracted @ ${item.candidate.startSec}s`,
      reason: item.reason,
      viralityScore: item.score,
      source: "heuristic",
      rubric: item.rubric,
    });
  }

  return picked.sort((a, b) => a.startSec - b.startSec);
}

function extractJsonObject(raw: string): unknown {
  const trimmed = raw.trim().replace(/^```(?:json)?\s*/i, "").replace(/```$/, "").trim();
  const start = trimmed.indexOf("{");
  const end = trimmed.lastIndexOf("}");
  if (start === -1 || end <= start) return null;
  return JSON.parse(trimmed.slice(start, end + 1));
}

export function buildPeakCutRankingPrompt(
  candidates: ClipCandidateWindow[],
  maxShorts: number,
  targetDurationSec: number
): string {
  const lines = candidates.map(
    (c) => `[${c.index}] ${c.startSec}s–${c.endSec}s (${c.durationSec}s, ${c.wordsPerSec} wps): ${c.text.slice(0, 320)}`
  );
  return [
    `You are a senior short-form video editor. Pick up to ${maxShorts} non-overlapping viral clips (~${targetDurationSec}s each) from the transcript windows below.`,
    "Score each clip on hook density, standalone completeness, emotional arc, quotability, pacing, and information density.",
    "Return ONLY strict JSON matching:",
    '{"clips":[{"candidateIndex":0,"startSec":0,"endSec":30,"title":"Short catchy title","hookText":"Opening line","summary":"1-sentence takeaway","reason":"Why it hooks viewers","viralityScore":88}]}',
    "Candidate windows:",
    ...lines,
  ].join("\n");
}

/**
 * PeakCut-style viral moment ranker: tries optional LLM ranking first (validated strictly with Zod),
 * then cleanly fills/falls back to deterministic rubric scoring on offline/invalid/partial outputs.
 */
export async function rankViralClipsWithLlm(params: {
  words: TimedWord[];
  totalDurationSec: number;
  maxShorts: number;
  targetDurationSec: number;
  llmRanker?: LlmHighlightRankerFn;
}): Promise<RankedViralClip[]> {
  const { words, totalDurationSec, maxShorts, targetDurationSec, llmRanker } = params;
  const candidates = buildCandidateWindows(words, totalDurationSec, targetDurationSec);
  if (candidates.length === 0) return [];

  const minGapSec = Math.min(3, Math.max(0.5, totalDurationSec / 20));
  const heuristic = selectHeuristicViralClips(candidates, maxShorts, minGapSec);
  if (!llmRanker || words.length === 0) {
    return heuristic;
  }

  try {
    const prompt = buildPeakCutRankingPrompt(candidates, maxShorts, targetDurationSec);
    const raw = await llmRanker(prompt);
    const parsedJson = extractJsonObject(raw);
    const parsed = LlmRankingResponseSchema.safeParse(parsedJson);
    if (!parsed.success) return heuristic;

    const llmClips: RankedViralClip[] = [];
    for (const pick of parsed.data.clips.sort((a, b) => b.viralityScore - a.viralityScore)) {
      if (llmClips.length >= maxShorts) break;
      const cand = pick.candidateIndex !== undefined ? candidates[pick.candidateIndex] : undefined;
      const startSec = round1(clamp(cand ? cand.startSec : pick.startSec, 0, Math.max(0, totalDurationSec - 1)));
      const endSec = round1(clamp(cand ? cand.endSec : pick.endSec, startSec + 1.5, totalDurationSec));
      if (endSec - startSec < 1.5) continue;
      if (llmClips.some((c) => overlapsSignificantly(c, { startSec, endSec }))) continue;

      const rubric = cand ? scoreCandidateWindow(cand).rubric : {
        hookDensity: Math.round(pick.viralityScore),
        standaloneCompleteness: 80,
        emotionalArc: 78,
        quotability: 80,
        pacing: 80,
        infoDensity: 78,
      };
      llmClips.push({
        startSec,
        endSec,
        durationSec: round1(endSec - startSec),
        title: pick.title.trim(),
        hookText: pick.hookText.trim(),
        summary: pick.summary.trim(),
        reason: pick.reason?.trim() || "Selected by AI viral moment ranker",
        viralityScore: Math.round(clamp(pick.viralityScore, 50, 99)),
        source: "llm",
        rubric,
      });
    }

    if (llmClips.length === 0) return heuristic;

    // Backfill remaining non-overlapping slots heuristically if LLM returned fewer than maxShorts.
    if (llmClips.length < maxShorts) {
      for (const h of heuristic) {
        if (llmClips.length >= maxShorts) break;
        if (!llmClips.some((c) => overlapsSignificantly(c, h))) {
          llmClips.push(h);
        }
      }
    }

    return llmClips.sort((a, b) => a.startSec - b.startSec);
  } catch {
    return heuristic;
  }
}
