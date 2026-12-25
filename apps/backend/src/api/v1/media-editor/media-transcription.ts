import type { Request, Response, NextFunction } from "express";
import { execFile } from "node:child_process";
import fs from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { promisify } from "node:util";
import multer from "multer";

const execFileAsync = promisify(execFile);

/**
 * Mobile transcription: the phone uploads the clip's AUDIO ONLY (m4a/wav/...), and we return
 * word-level timestamps from Whisper large-v3 (open-source model) on Groq, with OpenAI Whisper as the
 * fallback. Whisper also detects the spoken language. The order can be changed with STT_PROVIDER_ORDER.
 * The spoken language is detected by the provider unless the caller names one.
 * Cartesia STT is NOT used here — it is reserved exclusively for Voiceforce telephony.
 * Contract: docs/social-studio-mobile/AI_DIRECTOR_CONTRACT.md §1
 */

export const MAX_TRANSCRIBE_BYTES = 25 * 1024 * 1024;

export const ALLOWED_AUDIO_MIME_TYPES = new Set([
  "audio/mp4",
  "audio/m4a",
  "audio/x-m4a",
  "audio/aac",
  "audio/wav",
  "audio/x-wav",
  "audio/wave",
  "audio/mpeg",
  "audio/mp3",
  "audio/webm",
  "audio/ogg",
]);

export class TranscriptionUnavailableError extends Error {}
export class TranscriptionFailedError extends Error {}

export interface WordTimestamp {
  text: string;
  startMs: number;
  endMs: number;
  /** Who says the word ("S1", "S2"...), when speaker diarization ran (DIARIZE_WORKER_URL). */
  speaker?: string;
}

export const STT_PROVIDERS = ["groq", "openai", "gemini"] as const;
export type SttProvider = (typeof STT_PROVIDERS)[number];

export interface TranscriptionResponse {
  language: string;
  durationMs: number;
  text: string;
  words: WordTimestamp[];
  /** The provider that produced this transcript. */
  provider?: SttProvider;
  /** Distinct speakers found by diarization; absent when it did not run. */
  speakers?: number;
  /** labelled: words carry `speaker`; off: not configured; unavailable / failed: the words have no speakers. */
  diarization?: "labelled" | "off" | "unavailable" | "failed";
  /**
   * Word times refined by forced alignment (ALIGN_WORKER_URL): aligned. Otherwise the provider's times are kept and this
   * says why: off (not configured), unsupported (no model for the language), unavailable (worker down / loading) or
   * failed (bad answer).
   */
  alignment?: "aligned" | "off" | "unsupported" | "unavailable" | "failed";
  /** True when the optional FFmpeg pre-STT cleanup pass ran before transcription. */
  enhanced?: boolean;
  /** Echoed script mode (`native` | `roman_mix` | `roman_only`). */
  scriptMode?: ScriptMode;
}

export type ScriptMode = "native" | "roman_mix" | "roman_only";

export function normalizeScriptMode(raw: unknown): ScriptMode {
  const v = typeof raw === "string" ? raw.trim().toLowerCase() : "";
  if (v === "roman_mix" || v === "roman_only") return v;
  return "native";
}

const ROMAN_MIX_HINT =
  "Transcribe strictly in Roman Latin letters only (e.g. Hinglish/Tenglish style; do NOT output Devanagari, Telugu, Tamil, Bengali, or Arabic script). Keep English words in English.";
const ROMAN_ONLY_HINT =
  "Transcribe strictly in ASCII Roman Latin letters only with phonetic spelling; do NOT output non-Latin scripts.";

export function buildTranscriptionPrompt(userPrompt?: string, scriptMode: ScriptMode = "native"): string | undefined {
  const parts: string[] = [];
  if (scriptMode === "roman_mix") parts.push(ROMAN_MIX_HINT);
  else if (scriptMode === "roman_only") parts.push(ROMAN_ONLY_HINT);
  const cleanUser = userPrompt?.trim();
  if (cleanUser) parts.push(cleanUser);
  if (parts.length === 0) return undefined;
  return parts.join(" ").slice(0, 500);
}

/**
 * Optional FFmpeg pre-STT audio cleanup pass: band-limits speech (80 Hz–8 kHz),
 * applies gentle FFT denoise, and normalizes loudness (-16 LUFS).
 * Always falls back gracefully to the original buffer if FFmpeg is missing or fails.
 */
export async function enhanceAudioBuffer(
  audio: Buffer,
  filename: string,
  mimeType: string,
  options: { ffmpegBin?: string; timeoutMs?: number } = {}
): Promise<{ buffer: Buffer; filename: string; mimeType: string; enhanced: boolean }> {
  const ext = path.extname(filename || "").toLowerCase() || ".m4a";
  const tmpDir = await fs.mkdtemp(path.join(os.tmpdir(), "trimqa-stt-"));
  const inPath = path.join(tmpDir, `in${ext}`);
  const outPath = path.join(tmpDir, "enhanced.m4a");
  try {
    await fs.writeFile(inPath, audio);
    const bin = options.ffmpegBin || process.env.FFMPEG_PATH || "ffmpeg";
    await execFileAsync(
      bin,
      [
        "-hide_banner",
        "-loglevel",
        "error",
        "-y",
        "-i",
        inPath,
        "-af",
        "highpass=f=80,lowpass=f=8000,afftdn=nf=-25,loudnorm=I=-16:TP=-1.5:LRA=11",
        "-ac",
        "1",
        "-ar",
        "16000",
        "-c:a",
        "aac",
        "-b:a",
        "64k",
        outPath,
      ],
      { timeout: options.timeoutMs ?? 25_000 }
    );
    const outBuf = await fs.readFile(outPath);
    if (outBuf.length < 256) {
      return { buffer: audio, filename, mimeType, enhanced: false };
    }
    return { buffer: outBuf, filename: "enhanced.m4a", mimeType: "audio/mp4", enhanced: true };
  } catch (err: any) {
    console.warn("[Transcribe] enhanceAudio skipped (passthrough):", err?.code || err?.message || err);
    return { buffer: audio, filename, mimeType, enhanced: false };
  } finally {
    await fs.rm(tmpDir, { recursive: true, force: true }).catch(() => {});
  }
}

export interface SpeakerTurn {
  speaker: string;
  startMs: number;
  endMs: number;
}

/**
 * Who speaks when, from the diarize worker (services/diarize-worker: pyannote speaker-diarization-community-1).
 * Null when it is not configured; throws DiarizationUnavailableError when it is down / loading, so the transcript is
 * still returned (without speakers) and the reason is reported.
 */
export class DiarizationUnavailableError extends Error {}

export async function diarizeAudio(
  audio: Buffer,
  filename: string,
  mimeType: string,
  fetchImpl: typeof fetch = fetch,
  env: Record<string, string | undefined> = process.env
): Promise<SpeakerTurn[] | null> {
  const url = (env.DIARIZE_WORKER_URL || "").replace(/\/+$/, "");
  const secret = env.DIARIZE_WORKER_SECRET || env.TREND_WORKER_SECRET || "";
  if (!url) return null;
  const form = new FormData();
  form.append("audio", new Blob([new Uint8Array(audio)], { type: mimeType }), filename || "audio.m4a");
  const res = await fetchImpl(`${url}/diarize`, {
    method: "POST",
    headers: { "X-Worker-Secret": secret },
    body: form,
    signal: AbortSignal.timeout(Number(env.DIARIZE_TIMEOUT_MS) || 120_000),
  });
  if (!res.ok) throw new DiarizationUnavailableError(`diarize worker answered ${res.status}`);
  const data: any = await res.json();
  const segs: any[] = Array.isArray(data?.segments) ? data.segments : [];
  return segs
    .filter((s) => typeof s?.speaker === "string" && typeof s?.startMs === "number" && typeof s?.endMs === "number" && s.endMs > s.startMs)
    .map((s) => ({ speaker: String(s.speaker).slice(0, 40), startMs: Math.round(s.startMs), endMs: Math.round(s.endMs) }))
    .sort((a, b) => a.startMs - b.startMs);
}

/**
 * Gives each word the speaker whose turn overlaps it most; a word in a gap between turns takes the nearest turn
 * within 500 ms, otherwise it stays unlabelled (never guessed).
 */
export function labelWordsWithSpeakers(words: WordTimestamp[], turns: SpeakerTurn[], maxGapMs = 500): WordTimestamp[] {
  if (!turns.length) return words.map(({ speaker: _s, ...w }) => w);
  let from = 0;
  return words.map(({ speaker: _s, ...w }) => {
    while (from < turns.length && turns[from].endMs < w.startMs - maxGapMs) from++;
    let best: SpeakerTurn | undefined;
    let bestOverlap = 0;
    let nearest: SpeakerTurn | undefined;
    let nearestGap = Infinity;
    for (let i = from; i < turns.length && turns[i].startMs <= w.endMs + maxGapMs; i++) {
      const t = turns[i];
      const overlap = Math.min(w.endMs, t.endMs) - Math.max(w.startMs, t.startMs);
      if (overlap > bestOverlap) {
        bestOverlap = overlap;
        best = t;
      }
      const gap = Math.max(t.startMs - w.endMs, w.startMs - t.endMs, 0);
      if (gap < nearestGap) {
        nearestGap = gap;
        nearest = t;
      }
    }
    const who = best ?? (nearest && nearestGap <= maxGapMs ? nearest : undefined);
    return who ? { ...w, speaker: who.speaker } : w;
  });
}

export class AlignmentUnavailableError extends Error {}
export class AlignmentUnsupportedError extends Error {}

/**
 * Word times refined by the align worker (services/align-worker: wav2vec2 CTC forced alignment). Sends the same
 * extracted audio /transcribe received, plus the provider's words. Null when ALIGN_WORKER_URL is not set; throws when
 * the worker is down, has no model for the language, or answers with something that does not match the words sent.
 * The caller keeps the provider's times in every one of those cases.
 */
export async function alignWordTimes(
  audio: Buffer,
  filename: string,
  mimeType: string,
  words: WordTimestamp[],
  language: string,
  fetchImpl: typeof fetch = fetch,
  env: Record<string, string | undefined> = process.env
): Promise<WordTimestamp[] | null> {
  const url = (env.ALIGN_WORKER_URL || "").replace(/\/+$/, "");
  if (!url) return null;
  if (!words.length) return words;
  const secret = env.ALIGN_WORKER_SECRET || env.TREND_WORKER_SECRET || "";
  const form = new FormData();
  form.append("audio", new Blob([new Uint8Array(audio)], { type: mimeType }), filename || "audio.m4a");
  form.append("words", JSON.stringify(words.map((w) => ({ text: w.text, startMs: w.startMs, endMs: w.endMs }))));
  form.append("language", language);
  const res = await fetchImpl(`${url}/align`, {
    method: "POST",
    headers: { "X-Worker-Secret": secret },
    body: form,
    signal: AbortSignal.timeout(Number(env.ALIGN_TIMEOUT_MS) || 60_000),
  });
  if (res.status === 422) throw new AlignmentUnsupportedError(`align worker has no model for "${language}"`);
  if (!res.ok) throw new AlignmentUnavailableError(`align worker answered ${res.status}`);
  const data: any = await res.json();
  const out: any[] = Array.isArray(data?.words) ? data.words : [];
  if (out.length !== words.length) throw new Error(`align worker returned ${out.length} words for ${words.length}`);
  return words.map((w, i) => {
    const s = Number(out[i]?.startMs);
    const e = Number(out[i]?.endMs);
    // Text always stays the provider's; a malformed time keeps the provider's time for that word.
    if (!Number.isFinite(s) || !Number.isFinite(e) || s < 0 || e < s) return w;
    return { ...w, startMs: Math.round(s), endMs: Math.round(e) };
  });
}

/**
 * Transcript plus speakers: STT and diarization run at the same time; a diarization failure never fails the transcript.
 * When ALIGN_WORKER_URL is set the word times are then refined by forced alignment (before speakers are assigned, so
 * labels follow the refined times); an alignment failure keeps the provider's times.
 */
export async function transcribeWithSpeakers(
  audio: Buffer,
  filename: string,
  mimeType: string,
  language = AUTO_LANGUAGE,
  fetchImpl: typeof fetch = fetch,
  credentialsOverride?: SttCredentials,
  env: Record<string, string | undefined> = process.env,
  prompt?: string
): Promise<TranscriptionResponse> {
  const diar = diarizeAudio(audio, filename, mimeType, fetchImpl, env).then(
    (turns) => ({ turns, error: undefined as unknown }),
    (error) => ({ turns: undefined, error })
  );
  const provided = await transcribeAudioBuffer(audio, filename, mimeType, language, fetchImpl, credentialsOverride, prompt);
  let transcript: TranscriptionResponse;
  try {
    const refined = await alignWordTimes(audio, filename, mimeType, provided.words, provided.language, fetchImpl, env);
    transcript = refined ? { ...provided, words: refined, alignment: "aligned" } : { ...provided, alignment: "off" };
  } catch (err: any) {
    console.warn("[Transcribe] alignment skipped:", err?.message || err);
    const why = err instanceof AlignmentUnsupportedError ? "unsupported" : err instanceof AlignmentUnavailableError ? "unavailable" : "failed";
    transcript = { ...provided, alignment: why };
  }
  const d = await diar;
  if (d.error !== undefined) {
    console.warn("[Transcribe] diarization skipped:", (d.error as any)?.message || d.error);
    return { ...transcript, diarization: d.error instanceof DiarizationUnavailableError ? "unavailable" : "failed" };
  }
  if (d.turns === null || d.turns === undefined) return { ...transcript, diarization: "off" };
  const words = labelWordsWithSpeakers(transcript.words, d.turns);
  const speakers = new Set(words.map((w) => w.speaker).filter(Boolean)).size;
  return { ...transcript, words, speakers, diarization: "labelled" };
}

export interface SttCredentials {
  groqKey?: string;
  openaiKey?: string;
  geminiKey?: string;
}

/** Let the provider detect the spoken language. */
export const AUTO_LANGUAGE = "auto";

/** Whisper reports the detected language by English name; the contract returns ISO-639-1. */
const WHISPER_LANGUAGE_CODES: Record<string, string> = {
  afrikaans: "af", albanian: "sq", amharic: "am", arabic: "ar", armenian: "hy", assamese: "as", azerbaijani: "az",
  bashkir: "ba", basque: "eu", belarusian: "be", bengali: "bn", bosnian: "bs", breton: "br", bulgarian: "bg",
  burmese: "my", cantonese: "yue", castilian: "es", catalan: "ca", chinese: "zh", croatian: "hr", czech: "cs",
  danish: "da", dutch: "nl", english: "en", estonian: "et", faroese: "fo", finnish: "fi", flemish: "nl",
  french: "fr", galician: "gl", georgian: "ka", german: "de", greek: "el", gujarati: "gu", haitian: "ht",
  "haitian creole": "ht", hausa: "ha", hawaiian: "haw", hebrew: "he", hindi: "hi", hungarian: "hu",
  icelandic: "is", indonesian: "id", italian: "it", japanese: "ja", javanese: "jw", kannada: "kn", kazakh: "kk",
  khmer: "km", korean: "ko", lao: "lo", latin: "la", latvian: "lv", lingala: "ln", lithuanian: "lt",
  luxembourgish: "lb", macedonian: "mk", malagasy: "mg", malay: "ms", malayalam: "ml", maltese: "mt",
  mandarin: "zh", maori: "mi", marathi: "mr", moldavian: "ro", moldovan: "ro", mongolian: "mn", myanmar: "my",
  nepali: "ne", norwegian: "no", nynorsk: "nn", occitan: "oc", panjabi: "pa", pashto: "ps", persian: "fa",
  polish: "pl", portuguese: "pt", punjabi: "pa", pushto: "ps", romanian: "ro", russian: "ru", sanskrit: "sa",
  serbian: "sr", shona: "sn", sindhi: "sd", sinhala: "si", sinhalese: "si", slovak: "sk", slovenian: "sl",
  somali: "so", spanish: "es", sundanese: "su", swahili: "sw", swedish: "sv", tagalog: "tl", tajik: "tg",
  tamil: "ta", tatar: "tt", telugu: "te", thai: "th", tibetan: "bo", turkish: "tr", turkmen: "tk",
  ukrainian: "uk", urdu: "ur", uzbek: "uz", valencian: "ca", vietnamese: "vi", welsh: "cy", yiddish: "yi",
  yoruba: "yo",
};

/**
 * Request language: a two-letter code, or AUTO_LANGUAGE when the caller sent nothing usable
 * (region suffixes such as "hi-IN" are dropped: Whisper takes the base code only).
 */
export function normalizeRequestLanguage(raw: unknown): string {
  const v = typeof raw === "string" ? raw.trim().toLowerCase() : "";
  const m = /^([a-z]{2})(-[a-z]{2})?$/.exec(v);
  return m ? m[1] : AUTO_LANGUAGE;
}

/**
 * ISO code of the language the provider reported. Falls back to the requested code; "und" when
 * detection was asked for and the provider named nothing we know.
 */
export function resolveDetectedLanguage(reported: unknown, requested: string): string {
  const v = typeof reported === "string" ? reported.trim().toLowerCase() : "";
  if (WHISPER_LANGUAGE_CODES[v]) return WHISPER_LANGUAGE_CODES[v];
  if (/^[a-z]{2,3}$/.test(v)) return v;
  return requested === AUTO_LANGUAGE ? "und" : requested;
}

const GROQ_STT_URL = "https://api.groq.com/openai/v1/audio/transcriptions";
const OPENAI_STT_URL = "https://api.openai.com/v1/audio/transcriptions";

/** Throws when no STT key is configured; never falls back to a literal. */
export function requireSttCredentials(override?: SttCredentials): SttCredentials {
  const groqKey = override?.groqKey || process.env.GROQ_API_KEY;
  const openaiKey = override?.openaiKey || process.env.OPENAI_API_KEY;
  const geminiKey = override?.geminiKey || process.env.GEMINI_API_KEY || process.env.GOOGLE_API_KEY;
  if (!groqKey && !openaiKey && !geminiKey) {
    throw new TranscriptionUnavailableError("No STT key configured on server (set GROQ_API_KEY, OPENAI_API_KEY, or GEMINI_API_KEY).");
  }
  return { groqKey, openaiKey, geminiKey };
}

/**
 * Providers to try, in order, limited to those with a key. STT_PROVIDER_ORDER (comma list, e.g.
 * "openai,groq,gemini") overrides the default groq → openai → gemini.
 */
export function sttProviderOrder(creds: SttCredentials, envOrder: string | undefined = process.env.STT_PROVIDER_ORDER): SttProvider[] {
  const asked = (envOrder || "")
    .split(",")
    .map((x) => x.trim().toLowerCase())
    .filter((x): x is SttProvider => (STT_PROVIDERS as readonly string[]).includes(x));
  const order = asked.length ? Array.from(new Set(asked)) : [...STT_PROVIDERS];
  const has: Record<SttProvider, boolean> = { groq: !!creds.groqKey, openai: !!creds.openaiKey, gemini: !!creds.geminiKey };
  return order.filter((p) => has[p]);
}

interface SttCall {
  audio: Buffer;
  filename: string;
  mimeType: string;
  language: string;
  prompt?: string;
  fetchImpl: typeof fetch;
}

const toResult = (provider: SttProvider, c: SttCall, text: string, words: WordTimestamp[], reportedLanguage: unknown, durationSec: unknown): TranscriptionResponse | null => {
  // Text without word timings is unusable for captions: let the next provider try.
  if (words.length === 0 && text) return null;
  const dur = typeof durationSec === "number" ? durationSec : words.length ? words[words.length - 1].endMs / 1000 : 0;
  return { language: resolveDetectedLanguage(reportedLanguage, c.language), durationMs: Math.round(dur * 1000), text, words, provider };
};

/** Groq / OpenAI Whisper (same API shape). */
async function whisperTranscribe(provider: "groq" | "openai", key: string, c: SttCall): Promise<TranscriptionResponse | null> {
  const form = new FormData();
  form.append("file", new Blob([new Uint8Array(c.audio)], { type: c.mimeType }), c.filename || "audio.wav");
  // Groq: turbo is tuned for English; detection and other languages need the full model.
  form.append("model", provider === "openai" ? "whisper-1" : c.language === "en" ? "whisper-large-v3-turbo" : "whisper-large-v3");
  if (c.language !== AUTO_LANGUAGE) form.append("language", c.language);
  form.append("response_format", "verbose_json");
  form.append("timestamp_granularities[]", "word");
  if (c.prompt) form.append("prompt", c.prompt);

  const res = await c.fetchImpl(provider === "groq" ? GROQ_STT_URL : OPENAI_STT_URL, {
    method: "POST",
    headers: { Authorization: `Bearer ${key}` },
    body: form,
    signal: AbortSignal.timeout(provider === "groq" ? 30_000 : 60_000),
  });
  if (!res.ok) {
    const errBody = await res.text().catch(() => "");
    console.warn(`[Transcribe] ${provider} Whisper error status ${res.status}:`, errBody.slice(0, 200));
    return null;
  }
  const data: any = await res.json();
  const rawWords: any[] = Array.isArray(data?.words) ? data.words : [];
  const words: WordTimestamp[] = rawWords
    .filter((w) => typeof w?.word === "string" && typeof w?.start === "number" && typeof w?.end === "number")
    .map((w) => ({
      text: String(w.word).trim(),
      startMs: Math.max(0, Math.round(w.start * 1000)),
      endMs: Math.max(0, Math.round(w.end * 1000)),
    }))
    .filter((w) => w.text.length > 0 && w.endMs >= w.startMs);
  const text: string = typeof data?.text === "string" ? data.text.trim() : "";
  return toResult(provider, c, text, words, data?.language, data?.duration);
}

/** Gemini multimodal audio transcription fallback with word-level timestamps. */
async function geminiTranscribe(key: string, c: SttCall): Promise<TranscriptionResponse | null> {
  const base64Audio = c.audio.toString("base64");
  const langHint = c.language === AUTO_LANGUAGE
    ? "Detect the spoken language and return its ISO-639-1 two-letter code."
    : `The spoken language is "${c.language}".`;
  const prompt = [
    `Transcribe this audio verbatim. ${langHint}`,
    ...(c.prompt ? [`Optional spelling/brand context (only use if heard in the audio): ${c.prompt}`] : []),
    `Return ONLY valid JSON with this exact shape:`,
    `{"language":"en","durationMs":0,"text":"full transcript","words":[{"text":"word","startMs":0,"endMs":300}]}`,
    `Every spoken word must appear in order with best-estimate millisecond startMs and endMs timings.`,
  ].join("\n");

  const normMime = (() => {
    const m = (c.mimeType || "audio/wav").toLowerCase().split(";")[0].trim();
    if (m === "audio/x-m4a" || m === "audio/m4a") return "audio/mp4";
    if (m === "audio/x-wav" || m === "audio/wave") return "audio/wav";
    if (m === "audio/mp3") return "audio/mpeg";
    return m || "audio/wav";
  })();
  const models = ["gemini-3.5-flash-lite", "gemini-3.1-flash-lite", "gemini-3.8-flash"];
  for (const model of models) {
    try {
      const url = `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent?key=${encodeURIComponent(key)}`;
      const res = await c.fetchImpl(url, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          contents: [
            {
              parts: [
                { inlineData: { mimeType: normMime, data: base64Audio } },
                { text: prompt },
              ],
            },
          ],
          generationConfig: { responseMimeType: "application/json", maxOutputTokens: 16384 },
        }),
        signal: AbortSignal.timeout(90_000),
      });
      if (!res.ok) {
        const errBody = await res.text().catch(() => "");
        console.warn(`[Transcribe] gemini/${model} error status ${res.status}:`, errBody.slice(0, 200));
        if (res.status === 401 || res.status === 403) return null;
        continue;
      }
      const payload: any = await res.json();
      const finishReason = payload?.candidates?.[0]?.finishReason;
      if (finishReason === "MAX_TOKENS") {
        console.warn(`[Transcribe] gemini/${model} truncated (MAX_TOKENS); trying next model`);
        continue;
      }
      const rawText: string = payload?.candidates?.[0]?.content?.parts?.map((p: any) => p?.text || "").join("").trim() || "";
      if (!rawText) continue;
      const clean = rawText.replace(/^```(?:json)?\s*/i, "").replace(/\s*```$/, "");
      const parsed: any = JSON.parse(clean);
      const rawWords: any[] = Array.isArray(parsed?.words) ? parsed.words : [];
      const words: WordTimestamp[] = rawWords
        .filter((w) => typeof w?.text === "string" && typeof w?.startMs === "number" && typeof w?.endMs === "number")
        .map((w) => ({
          text: String(w.text).trim(),
          startMs: Math.max(0, Math.round(w.startMs)),
          endMs: Math.max(0, Math.round(w.endMs)),
        }))
        .filter((w) => w.text.length > 0 && w.endMs >= w.startMs);
      const text = typeof parsed?.text === "string" ? parsed.text.trim() : words.map((w) => w.text).join(" ");
      const durSec = typeof parsed?.durationMs === "number" && parsed.durationMs > 0 ? parsed.durationMs / 1000 : undefined;
      const out = toResult("gemini", c, text, words, parsed?.language, durSec);
      if (out) return out;
    } catch (err: any) {
      console.warn(`[Transcribe] gemini/${model} notice:`, err?.message || err);
    }
  }
  return null;
}

/** One provider, no fallback (used by the bake-off). Null when it failed or returned no word timings. */
export async function transcribeWithProvider(
  provider: SttProvider,
  creds: SttCredentials,
  audio: Buffer,
  filename: string,
  mimeType: string,
  language = AUTO_LANGUAGE,
  fetchImpl: typeof fetch = fetch,
  prompt?: string
): Promise<TranscriptionResponse | null> {
  const call: SttCall = { audio, filename, mimeType, language, prompt, fetchImpl };
  if (provider === "gemini") {
    if (!creds.geminiKey) return null;
    return geminiTranscribe(creds.geminiKey, call);
  }
  const key = provider === "groq" ? creds.groqKey : creds.openaiKey;
  if (!key) return null;
  try {
    return await whisperTranscribe(provider, key, call);
  } catch (err: any) {
    console.warn(`[Transcribe] ${provider} notice:`, err?.message || err);
    return null;
  }
}

/**
 * Sends audio to the configured STT providers in order and returns the first transcript with word timestamps.
 * Throws TranscriptionFailedError when every provider fails or returns no word timings.
 */
export async function transcribeAudioBuffer(
  audio: Buffer,
  filename: string,
  mimeType: string,
  language = AUTO_LANGUAGE,
  fetchImpl: typeof fetch = fetch,
  credentialsOverride?: SttCredentials,
  prompt?: string
): Promise<TranscriptionResponse> {
  const creds = requireSttCredentials(credentialsOverride);
  for (const provider of sttProviderOrder(creds)) {
    const result = await transcribeWithProvider(provider, creds, audio, filename, mimeType, language, fetchImpl, prompt);
    if (result) return result;
  }
  throw new TranscriptionFailedError("Speech-to-text did not succeed with any configured provider.");
}

const upload = multer({
  storage: multer.memoryStorage(),
  limits: { fileSize: MAX_TRANSCRIBE_BYTES, files: 1 },
  fileFilter: (_req, file, cb) => {
    if (ALLOWED_AUDIO_MIME_TYPES.has((file.mimetype || "").toLowerCase())) return cb(null, true);
    const err: any = new Error(`Unsupported audio type ${file.mimetype}`);
    err.code = "UNSUPPORTED_AUDIO_TYPE";
    cb(err);
  },
});

/** multer wrapper that maps upload errors to the contract's error codes. */
export function audioUpload(req: Request, res: Response, next: NextFunction) {
  upload.single("audio")(req, res, (err: any) => {
    if (!err) return next();
    if (err.code === "LIMIT_FILE_SIZE") {
      return res.status(413).json({ success: false, error: "AUDIO_TOO_LARGE", message: `Audio must be ${MAX_TRANSCRIBE_BYTES / (1024 * 1024)} MB or smaller.` });
    }
    if (err.code === "UNSUPPORTED_AUDIO_TYPE") {
      return res.status(415).json({ success: false, error: "UNSUPPORTED_AUDIO_TYPE", message: err.message });
    }
    return res.status(400).json({ success: false, error: "INVALID_UPLOAD", message: err.message });
  });
}

export function formatTranscriptionWords(
  words: Array<{ text: string; startMs: number; endMs: number; speaker?: string }>,
  opts: { punctuation?: boolean; titleCase?: boolean; showCurseWords?: boolean }
) {
  const punctuation = opts.punctuation !== false;
  const titleCase = opts.titleCase === true;
  const showCurseWords = opts.showCurseWords !== false;
  const curseRoots = new Set([
    "fuck", "fucking", "fucked", "fucker", "motherfucker",
    "shit", "shitty", "bullshit", "bitch", "bitches",
    "asshole", "bastard", "dick", "pussy", "cunt", "whore", "slut", "damn", "crap",
    "mc", "bc", "bhenchod", "madarchod", "chutiya", "gandu", "harami", "kamina", "saala",
  ]);
  const out: typeof words = [];
  for (const w of words) {
    let token = String(w.text || "").trim();
    if (!token) continue;
    if (!showCurseWords) {
      const bare = token.replace(/^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$/gu, "").toLowerCase();
      if (curseRoots.has(bare) && bare.length >= 2) {
        const masked = bare[0] + "*".repeat(bare.length - 1);
        token = token.replace(new RegExp(bare.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"), "i"), masked);
      }
    }
    if (!punctuation) {
      token = token.replace(/(?<!\d)[.,!?;:…"'“”‘’()[\]{}—–]+|[.,!?;:…"'“”‘’()[\]{}—–]+(?!\d)/g, "");
      if (!token.trim()) continue;
    }
    if (titleCase && token.length > 0) {
      const core = token.replace(/^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$/gu, "");
      if (core && !(core.length >= 2 && core.length <= 5 && /^[A-Z]+$/.test(core))) {
        const titled = core[0].toUpperCase() + core.slice(1).toLowerCase();
        token = token.replace(core, titled);
      }
    }
    out.push({ ...w, text: token });
  }
  return out;
}

export async function transcribeHandler(req: Request, res: Response) {
  const file = (req as any).file as { buffer: Buffer; originalname: string; mimetype: string } | undefined;
  if (!file) {
    return res.status(400).json({ success: false, error: "AUDIO_FILE_REQUIRED", message: "Upload the clip audio as multipart field 'audio'." });
  }
  const language = normalizeRequestLanguage(req.body?.language);
  const scriptMode = normalizeScriptMode(req.body?.scriptMode);
  const wantEnhance = req.body?.enhanceAudio === true || String(req.body?.enhanceAudio || "").toLowerCase() === "true";
  const punctuation = String(req.body?.punctuation ?? "true").toLowerCase() !== "false";
  const titleCase = String(req.body?.titleCase ?? "true").toLowerCase() !== "false";
  const showCurseWords = String(req.body?.showCurseWords ?? "true").toLowerCase() !== "false";
  const rawPrompt = typeof req.body?.prompt === "string" ? req.body.prompt.trim().slice(0, 500) : "";
  const prompt = buildTranscriptionPrompt(rawPrompt, scriptMode);

  let audioBuffer = file.buffer;
  let audioFilename = file.originalname;
  let audioMime = file.mimetype;
  let enhanced = false;
  if (wantEnhance) {
    const resEnhance = await enhanceAudioBuffer(audioBuffer, audioFilename, audioMime);
    audioBuffer = resEnhance.buffer;
    audioFilename = resEnhance.filename;
    audioMime = resEnhance.mimeType;
    enhanced = resEnhance.enhanced;
  }

  // Resolve STT keys directly from the Super Admin Panel AI Vault / Company Settings
  let resolvedOpenaiKey: string | undefined = process.env.OPENAI_API_KEY;
  let resolvedGroqKey: string | undefined = process.env.GROQ_API_KEY;
  let resolvedGeminiKey: string | undefined = process.env.GEMINI_API_KEY || process.env.GOOGLE_API_KEY;
  try {
    const { PlatformAiVaultService, AICompanyConfigService } = require("@workspace/ai");
    const userId = (req as any).user?.id;
    if (userId) {
      const { settings } = await AICompanyConfigService.getCompanyAISettings(String(userId));
      if (settings?.openaiKey) resolvedOpenaiKey = settings.openaiKey;
      if (settings?.groqKey) resolvedGroqKey = settings.groqKey;
      if (settings?.geminiKey) resolvedGeminiKey = settings.geminiKey;
    }
    if (!resolvedOpenaiKey || !resolvedGroqKey || !resolvedGeminiKey) {
      const vault = await PlatformAiVaultService.getDecryptedPlatformAiSettings();
      if (!resolvedOpenaiKey && vault?.openaiKey) resolvedOpenaiKey = vault.openaiKey;
      if (!resolvedGroqKey && vault?.groqKey) resolvedGroqKey = vault.groqKey;
      if (!resolvedGeminiKey && vault?.geminiKey) resolvedGeminiKey = vault.geminiKey;
    }
  } catch (err: any) {
    // Non-fatal, fallback to environment keys
  }

  try {
    const rawData = await transcribeWithSpeakers(
      audioBuffer,
      audioFilename,
      audioMime,
      language,
      fetch,
      { openaiKey: resolvedOpenaiKey, groqKey: resolvedGroqKey, geminiKey: resolvedGeminiKey },
      process.env,
      prompt
    );
    const words = formatTranscriptionWords(rawData.words, { punctuation, titleCase, showCurseWords });
    const data = { ...rawData, words, text: words.map((w) => w.text).join(" ") };
    return res.status(200).json({ success: true, data: { ...data, enhanced, scriptMode, punctuation, titleCase, showCurseWords } });
  } catch (err: any) {
    if (err instanceof TranscriptionUnavailableError) {
      return res.status(503).json({ success: false, error: "TRANSCRIPTION_UNAVAILABLE", message: "Transcription is not configured on the server." });
    }
    // Provider responses and internal errors are logged, never echoed to the client.
    console.error("[Transcribe]", err?.message || err);
    if (err instanceof TranscriptionFailedError) {
      return res.status(502).json({ success: false, error: "TRANSCRIPTION_FAILED", message: "Speech-to-text failed for this clip. Please try again." });
    }
    return res.status(500).json({ success: false, error: "INTERNAL_ERROR", message: "Transcription failed" });
  }
}
