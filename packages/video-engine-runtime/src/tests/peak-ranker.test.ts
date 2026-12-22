/** Run: npx tsx --test packages/video-engine-runtime/src/tests/peak-ranker.test.ts */
import test from "node:test";
import assert from "node:assert/strict";
import {
  buildCandidateWindows,
  rankViralClipsWithLlm,
  scoreCandidateWindow,
  type TimedWord,
} from "../intelligence/peak-ranker";

function makeTimedTranscript(sentences: string[], startAt = 0, wordDur = 0.32): TimedWord[] {
  const words: TimedWord[] = [];
  let t = startAt;
  for (const s of sentences) {
    for (const raw of s.split(/\s+/)) {
      if (!raw) continue;
      words.push({
        word: raw,
        startSeconds: Number(t.toFixed(2)),
        endSeconds: Number((t + wordDur).toFixed(2)),
        isEmphasis: /\$|\d+%|never|secret|failed|million/i.test(raw),
      });
      t += wordDur + 0.04;
    }
    t += 0.6;
  }
  return words;
}

const SAMPLE_WORDS = makeTimedTranscript([
  "So today we are chatting about coffee and weather in general while setting up our mics.",
  "Why do 90% of founders lose their first $50000 on paid ads? The real secret is never starting without a hook.",
  "In this chapter we talk slowly about office chairs and keyboards for a little while.",
  "Stop wasting 10 hours a week on manual edits. This brutal mistake failed on three launches before we fixed pacing.",
  "Let us wrap up with a quick reminder to stay hydrated and drink water throughout the day.",
]);

const TOTAL_DUR = SAMPLE_WORDS[SAMPLE_WORDS.length - 1].endSeconds + 1;

test("buildCandidateWindows builds sentence-aligned windows within target range", () => {
  const cands = buildCandidateWindows(SAMPLE_WORDS, TOTAL_DUR, 8);
  assert.ok(cands.length >= 2, `expected >= 2 windows, got ${cands.length}`);
  for (const c of cands) {
    assert.ok(c.startSec >= 0 && c.endSec <= TOTAL_DUR);
    assert.ok(c.durationSec >= 2);
    assert.ok(c.text.length > 0);
  }
});

test("scoreCandidateWindow rewards strong hooks, numbers, and emotion over filler", () => {
  const cands = buildCandidateWindows(SAMPLE_WORDS, TOTAL_DUR, 8);
  const filler = cands.find((c) => /office chairs|coffee/i.test(c.text));
  const hook = cands.find((c) => /90%|50000|secret/i.test(c.text));
  assert.ok(filler && hook, "expected both filler and hook windows");
  const sFiller = scoreCandidateWindow(filler);
  const sHook = scoreCandidateWindow(hook);
  assert.ok(sHook.score > sFiller.score, `hook ${sHook.score} should beat filler ${sFiller.score}`);
  assert.ok(sHook.rubric.hookDensity >= 70);
  assert.ok(sHook.rubric.infoDensity >= 70);
});

test("rankViralClipsWithLlm selects non-overlapping clips when LLM returns valid JSON", async () => {
  const ranked = await rankViralClipsWithLlm({
    words: SAMPLE_WORDS,
    totalDurationSec: TOTAL_DUR,
    maxShorts: 2,
    targetDurationSec: 8,
    llmRanker: async () =>
      JSON.stringify({
        clips: [
          {
            candidateIndex: 1,
            startSec: 5,
            endSec: 13,
            title: "Why 90% Lose $50k on Ads",
            hookText: "Why do 90% of founders lose their first $50000?",
            summary: "Always validate the hook before spending on ads.",
            reason: "Strong contrarian hook with concrete loss metric",
            viralityScore: 94,
          },
          {
            candidateIndex: 1, // intentional duplicate overlap — should be rejected
            startSec: 5,
            endSec: 13,
            title: "Duplicate",
            hookText: "Duplicate",
            summary: "Duplicate",
            viralityScore: 91,
          },
        ],
      }),
  });
  assert.equal(ranked.length, 2, "should keep 1 LLM pick and backfill 1 non-overlapping heuristic clip");
  assert.equal(ranked.filter((r) => r.source === "llm").length, 1);
  assert.equal(ranked.filter((r) => r.source === "heuristic").length, 1);
  assert.ok(ranked[0].endSec <= ranked[1].startSec + 0.5 || ranked[1].endSec <= ranked[0].startSec + 0.5);
});

test("rankViralClipsWithLlm falls back gracefully on invalid LLM output or network error", async () => {
  const badJson = await rankViralClipsWithLlm({
    words: SAMPLE_WORDS,
    totalDurationSec: TOTAL_DUR,
    maxShorts: 2,
    targetDurationSec: 8,
    llmRanker: async () => "not valid json {{{",
  });
  assert.ok(badJson.length >= 1);
  assert.ok(badJson.every((c) => c.source === "heuristic"));

  const thrown = await rankViralClipsWithLlm({
    words: SAMPLE_WORDS,
    totalDurationSec: TOTAL_DUR,
    maxShorts: 2,
    targetDurationSec: 8,
    llmRanker: async () => {
      throw new Error("provider 502");
    },
  });
  assert.ok(thrown.length >= 1);
  assert.ok(thrown.every((c) => c.source === "heuristic"));
});

test("rankViralClipsWithLlm handles empty transcript without throwing", async () => {
  const empty = await rankViralClipsWithLlm({
    words: [],
    totalDurationSec: 90,
    maxShorts: 3,
    targetDurationSec: 25,
  });
  assert.equal(empty.length, 3);
  assert.ok(empty.every((c) => c.source === "heuristic" && c.durationSec >= 3));
});
