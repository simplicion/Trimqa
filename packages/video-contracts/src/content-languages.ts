/**
 * Global & Indian Multilingual Content Language Engine (zero hardcoded lists inside AI prompts).
 *
 * Separate from app UI language (app chrome stays English) and separate from Whisper's fixed 36-language
 * `caption-languages.ts` spec (which we import and extend here so zero metadata is duplicated).
 *
 * Supports:
 * - 68+ popular global + ALL 22 scheduled Indian regional languages + major spoken dialects
 * - Per-format project defaults: `video`, `carousel`, `textPost`
 * - 3 writing modes: `native` (native script), `roman_mix` ("-lish" code-mix in English letters,
 *   e.g. Hinglish, Tenglish, Tanglish, Marathilish), and `roman_only` (pure transliteration)
 * - Free-text `customName` / `customStyle` so users are never restricted to the catalog.
 */
import { z } from "zod";
import { CAPTION_LANGUAGES } from "./caption-languages";
import type { WritingScript } from "./caption-style-v2";

export const SCRIPT_MODES = ["native", "roman_mix", "roman_only"] as const;
export type ScriptMode = (typeof SCRIPT_MODES)[number];

export const ENGLISH_MIX_LEVELS = ["light", "balanced", "heavy"] as const;
export type EnglishMixLevel = (typeof ENGLISH_MIX_LEVELS)[number];

export interface ContentLanguageOption {
  /** BCP-47 tag (e.g. "en", "hi", "te", "mr", "fr", "zh-Hans"). */
  code: string;
  /** English display name. */
  name: string;
  /** Native script display name. */
  nativeName: string;
  /** Group used in the searchable picker UI. */
  region: "popular" | "indian" | "global";
  /** Friendly name when `scriptMode == "roman_mix"` (e.g. Hinglish, Tenglish, Marathilish). */
  mixLabel?: string;
  script: WritingScript | "hebrew" | "greek" | "sinhala" | "burmese" | "khmer" | "ethiopic";
  rtl: boolean;
  /** Recommended font stack (Google Fonts / Noto, SIL OFL) for native script rendering. */
  fontStack: string[];
  /** Natural spoken words-per-minute baseline for teleprompter & duration estimates. */
  spokenWpm: number;
  /** Optional quick example shown in the picker UI. */
  romanMixExample?: string;
}

const CAPTION_BY_CODE = new Map(CAPTION_LANGUAGES.map((l) => [l.code, l]));

function fromCaption(
  code: string,
  overrides: Partial<ContentLanguageOption> & { region: ContentLanguageOption["region"]; spokenWpm?: number }
): ContentLanguageOption {
  const base = CAPTION_BY_CODE.get(code);
  return {
    code,
    name: overrides.name ?? base?.name ?? code,
    nativeName: overrides.nativeName ?? base?.nativeName ?? code,
    region: overrides.region,
    mixLabel: overrides.mixLabel,
    script: overrides.script ?? base?.script ?? "latin",
    rtl: overrides.rtl ?? base?.rtl ?? false,
    fontStack: overrides.fontStack ?? base?.fontStack ?? ["Inter", "Noto Sans"],
    spokenWpm: overrides.spokenWpm ?? (base?.script === "latin" ? 145 : 118),
    romanMixExample: overrides.romanMixExample,
  };
}

/**
 * Single source of truth for content-generation languages (exported to Dart via
 * `packages/video-contracts/scripts/gen-content-languages-dart.ts`).
 */
export const CONTENT_LANGUAGES: readonly ContentLanguageOption[] = [
  // ── Core & Indian Regional (All 22 Scheduled + Major Spoken) ──
  fromCaption("en", { region: "popular", spokenWpm: 150 }),
  fromCaption("hi", {
    region: "popular",
    mixLabel: "Hinglish",
    spokenWpm: 125,
    romanMixExample: "Aapka hook strong hai — bas pehle 3 seconds tight karo.",
  }),
  fromCaption("mr", {
    region: "popular",
    mixLabel: "Marathilish",
    spokenWpm: 120,
    romanMixExample: "He khup simple aahe — fakt ek clear hook vapra.",
  }),
  fromCaption("te", {
    region: "popular",
    mixLabel: "Tenglish",
    spokenWpm: 118,
    romanMixExample: "Idi chala simple — first 3 seconds lo viewer ni hook cheyandi.",
  }),
  fromCaption("ta", {
    region: "popular",
    mixLabel: "Tanglish",
    spokenWpm: 116,
    romanMixExample: "Idhu romba easy — first 3 seconds la audience ah stop pannunga.",
  }),
  fromCaption("kn", {
    region: "indian",
    mixLabel: "Kanglish",
    spokenWpm: 118,
    romanMixExample: "Idu thumba simple — ondu strong hook jothe start maadi.",
  }),
  fromCaption("ml", {
    region: "indian",
    mixLabel: "Manglish",
    spokenWpm: 115,
    romanMixExample: "Ithu valare simple aanu — aadhyam nallaoru hook idu.",
  }),
  fromCaption("bn", {
    region: "indian",
    mixLabel: "Benglish",
    spokenWpm: 122,
    romanMixExample: "Eta khub sohoj — prothom 3 second e strong hook din.",
  }),
  fromCaption("gu", {
    region: "indian",
    mixLabel: "Gujlish",
    spokenWpm: 122,
    romanMixExample: "Aa ekdam simple che — bas first 3 seconds strong rakho.",
  }),
  fromCaption("pa", {
    region: "indian",
    mixLabel: "Punglish",
    spokenWpm: 125,
    romanMixExample: "Eh bahut simple hai — pehle 3 second vich hook pakao.",
  }),
  fromCaption("ur", {
    region: "indian",
    mixLabel: "Urdish",
    spokenWpm: 124,
    romanMixExample: "Yeh bohat aasaan hai — bas shuru ke 3 second strong rakhein.",
  }),
  fromCaption("or", { region: "indian", mixLabel: "Odlish", spokenWpm: 118 }),
  fromCaption("as", { region: "indian", mixLabel: "Assamlish", spokenWpm: 120 }),
  fromCaption("ne", { region: "indian", mixLabel: "Neplish", spokenWpm: 122 }),
  fromCaption("sd", { region: "indian", mixLabel: "Sindhlish", spokenWpm: 122 }),
  { code: "ks", name: "Kashmiri", nativeName: "कॉशुर / کٲشُر", region: "indian", mixLabel: "Kashmirish", script: "devanagari", rtl: false, fontStack: ["Noto Sans Devanagari", "Noto Nastaliq Urdu", "Noto Sans"], spokenWpm: 118 },
  { code: "kok", name: "Konkani", nativeName: "कोंकणी", region: "indian", mixLabel: "Konkanish", script: "devanagari", rtl: false, fontStack: ["Noto Sans Devanagari", "Noto Sans"], spokenWpm: 120 },
  { code: "mai", name: "Maithili", nativeName: "मैथिली", region: "indian", mixLabel: "Maithilish", script: "devanagari", rtl: false, fontStack: ["Noto Sans Devanagari", "Noto Sans"], spokenWpm: 120 },
  { code: "bho", name: "Bhojpuri", nativeName: "भोजपुरी", region: "indian", mixLabel: "Bhojlish", script: "devanagari", rtl: false, fontStack: ["Noto Sans Devanagari", "Noto Sans"], spokenWpm: 125 },
  { code: "doi", name: "Dogri", nativeName: "डोगरी", region: "indian", mixLabel: "Dogrish", script: "devanagari", rtl: false, fontStack: ["Noto Sans Devanagari", "Noto Sans"], spokenWpm: 120 },
  { code: "mni", name: "Manipuri", nativeName: "মৈতৈলোন্", region: "indian", mixLabel: "Manipurlish", script: "bengali", rtl: false, fontStack: ["Noto Sans Bengali", "Noto Sans"], spokenWpm: 116 },
  { code: "sat", name: "Santali", nativeName: "ᱥᱟᱱᱛᱟᱲᱤ", region: "indian", mixLabel: "Santalish", script: "fallback", rtl: false, fontStack: ["Noto Sans Ol Chiki", "Noto Sans"], spokenWpm: 116 },
  { code: "sa", name: "Sanskrit", nativeName: "संस्कृतम्", region: "indian", script: "devanagari", rtl: false, fontStack: ["Noto Sans Devanagari", "Noto Sans"], spokenWpm: 110 },
  { code: "brx", name: "Bodo", nativeName: "बर'", region: "indian", script: "devanagari", rtl: false, fontStack: ["Noto Sans Devanagari", "Noto Sans"], spokenWpm: 116 },

  // ── Popular Global ──
  fromCaption("es", { region: "popular", mixLabel: "Spanglish", spokenWpm: 155 }),
  fromCaption("fr", { region: "popular", mixLabel: "Franglais", spokenWpm: 148 }),
  fromCaption("de", { region: "popular", mixLabel: "Denglisch", spokenWpm: 132 }),
  fromCaption("pt", { region: "popular", mixLabel: "Portuglish", spokenWpm: 150 }),
  fromCaption("ar", { region: "popular", mixLabel: "Arabizi", spokenWpm: 128 }),
  fromCaption("ja", { region: "popular", mixLabel: "Janglish", spokenWpm: 115 }),
  fromCaption("ko", { region: "popular", mixLabel: "Konglish", spokenWpm: 118 }),
  fromCaption("zh-Hans", { region: "popular", mixLabel: "Chinglish", spokenWpm: 115 }),
  fromCaption("zh-Hant", { region: "global", mixLabel: "Chinglish (Trad)", spokenWpm: 115 }),

  // ── Additional Global Languages ──
  fromCaption("it", { region: "global", mixLabel: "Itanglish", spokenWpm: 150 }),
  { code: "nl", name: "Dutch", nativeName: "Nederlands", region: "global", mixLabel: "Dunglish", script: "latin", rtl: false, fontStack: ["Inter", "Noto Sans"], spokenWpm: 140 },
  { code: "pl", name: "Polish", nativeName: "Polski", region: "global", mixLabel: "Ponglish", script: "latin", rtl: false, fontStack: ["Inter", "Noto Sans"], spokenWpm: 132 },
  fromCaption("ru", { region: "global", mixLabel: "Runglish", spokenWpm: 130 }),
  fromCaption("uk", { region: "global", spokenWpm: 130 }),
  fromCaption("tr", { region: "global", spokenWpm: 135 }),
  fromCaption("fa", { region: "global", mixLabel: "Finglish", spokenWpm: 126 }),
  { code: "he", name: "Hebrew", nativeName: "עברית", region: "global", mixLabel: "Hebrish", script: "hebrew", rtl: true, fontStack: ["Noto Sans Hebrew", "Noto Sans"], spokenWpm: 128 },
  { code: "el", name: "Greek", nativeName: "Ελληνικά", region: "global", mixLabel: "Greeklish", script: "greek", rtl: false, fontStack: ["Inter", "Noto Sans"], spokenWpm: 135 },
  fromCaption("id", { region: "global", mixLabel: "Indoglish", spokenWpm: 140 }),
  fromCaption("ms", { region: "global", mixLabel: "Manglish (MY)", spokenWpm: 140 }),
  fromCaption("vi", { region: "global", spokenWpm: 145 }),
  fromCaption("th", { region: "global", mixLabel: "Tinglish", spokenWpm: 125 }),
  fromCaption("fil", { region: "global", mixLabel: "Taglish", spokenWpm: 148 }),
  fromCaption("sw", { region: "global", mixLabel: "Sheng", spokenWpm: 138 }),
  { code: "sv", name: "Swedish", nativeName: "Svenska", region: "global", script: "latin", rtl: false, fontStack: ["Inter", "Noto Sans"], spokenWpm: 140 },
  { code: "nb", name: "Norwegian", nativeName: "Norsk", region: "global", script: "latin", rtl: false, fontStack: ["Inter", "Noto Sans"], spokenWpm: 140 },
  { code: "da", name: "Danish", nativeName: "Dansk", region: "global", script: "latin", rtl: false, fontStack: ["Inter", "Noto Sans"], spokenWpm: 140 },
  { code: "fi", name: "Finnish", nativeName: "Suomi", region: "global", script: "latin", rtl: false, fontStack: ["Inter", "Noto Sans"], spokenWpm: 126 },
  { code: "cs", name: "Czech", nativeName: "Čeština", region: "global", script: "latin", rtl: false, fontStack: ["Inter", "Noto Sans"], spokenWpm: 132 },
  { code: "ro", name: "Romanian", nativeName: "Română", region: "global", script: "latin", rtl: false, fontStack: ["Inter", "Noto Sans"], spokenWpm: 142 },
  { code: "hu", name: "Hungarian", nativeName: "Magyar", region: "global", script: "latin", rtl: false, fontStack: ["Inter", "Noto Sans"], spokenWpm: 130 },
  { code: "ca", name: "Catalan", nativeName: "Català", region: "global", script: "latin", rtl: false, fontStack: ["Inter", "Noto Sans"], spokenWpm: 148 },
  { code: "bg", name: "Bulgarian", nativeName: "Български", region: "global", script: "cyrillic", rtl: false, fontStack: ["Inter", "Noto Sans"], spokenWpm: 130 },
  { code: "hr", name: "Croatian", nativeName: "Hrvatski", region: "global", script: "latin", rtl: false, fontStack: ["Inter", "Noto Sans"], spokenWpm: 135 },
  { code: "sr", name: "Serbian", nativeName: "Српски", region: "global", script: "cyrillic", rtl: false, fontStack: ["Inter", "Noto Sans"], spokenWpm: 135 },
  { code: "sk", name: "Slovak", nativeName: "Slovenčina", region: "global", script: "latin", rtl: false, fontStack: ["Inter", "Noto Sans"], spokenWpm: 132 },
  { code: "si", name: "Sinhala", nativeName: "සිංහල", region: "global", mixLabel: "Singlish", script: "sinhala", rtl: false, fontStack: ["Noto Sans Sinhala", "Noto Sans"], spokenWpm: 118 },
  { code: "my", name: "Burmese", nativeName: "မြန်မာ", region: "global", script: "burmese", rtl: false, fontStack: ["Noto Sans Myanmar", "Noto Sans"], spokenWpm: 115 },
  { code: "km", name: "Khmer", nativeName: "ខ្មែរ", region: "global", script: "khmer", rtl: false, fontStack: ["Noto Sans Khmer", "Noto Sans"], spokenWpm: 115 },
  { code: "kk", name: "Kazakh", nativeName: "Қазақша", region: "global", script: "cyrillic", rtl: false, fontStack: ["Inter", "Noto Sans"], spokenWpm: 126 },
  { code: "uz", name: "Uzbek", nativeName: "Oʻzbekcha", region: "global", script: "latin", rtl: false, fontStack: ["Inter", "Noto Sans"], spokenWpm: 132 },
  { code: "am", name: "Amharic", nativeName: "አማርኛ", region: "global", script: "ethiopic", rtl: false, fontStack: ["Noto Sans Ethiopic", "Noto Sans"], spokenWpm: 120 },
  { code: "ha", name: "Hausa", nativeName: "Hausa", region: "global", script: "latin", rtl: false, fontStack: ["Inter", "Noto Sans"], spokenWpm: 136 },
  { code: "yo", name: "Yoruba", nativeName: "Yorùbá", region: "global", script: "latin", rtl: false, fontStack: ["Inter", "Noto Sans"], spokenWpm: 134 },
  { code: "zu", name: "Zulu", nativeName: "isiZulu", region: "global", script: "latin", rtl: false, fontStack: ["Inter", "Noto Sans"], spokenWpm: 132 },
  { code: "af", name: "Afrikaans", nativeName: "Afrikaans", region: "global", script: "latin", rtl: false, fontStack: ["Inter", "Noto Sans"], spokenWpm: 140 },
];

export const ContentLanguageSpecSchema = z.object({
  /** BCP-47 code from CONTENT_LANGUAGES or "custom". */
  code: z.string().min(2).max(24).default("en"),
  /** Custom language/dialect display name when code == "custom" (or user override). */
  customName: z.string().max(60).optional(),
  /** native = native script; roman_mix = "-lish" code-mix in English letters; roman_only = pure transliteration. */
  scriptMode: z.enum(SCRIPT_MODES).default("native"),
  /** English code-switch density when scriptMode == "roman_mix". */
  englishMixLevel: z.enum(ENGLISH_MIX_LEVELS).default("balanced"),
  /** Free-text nuance, e.g. "Casual Hyderabad tone, keep marketing terms in English". */
  customStyle: z.string().max(160).optional(),
});
export type ContentLanguageSpec = z.infer<typeof ContentLanguageSpecSchema>;

export const ProjectContentLanguagesSchema = z.object({
  video: ContentLanguageSpecSchema.default({ code: "en", scriptMode: "native", englishMixLevel: "balanced" }),
  carousel: ContentLanguageSpecSchema.default({ code: "en", scriptMode: "native", englishMixLevel: "balanced" }),
  textPost: ContentLanguageSpecSchema.default({ code: "en", scriptMode: "native", englishMixLevel: "balanced" }),
});
export type ProjectContentLanguages = z.infer<typeof ProjectContentLanguagesSchema>;

export const DEFAULT_CONTENT_LANGUAGE_SPEC: ContentLanguageSpec = {
  code: "en",
  scriptMode: "native",
  englishMixLevel: "balanced",
};

export const DEFAULT_PROJECT_CONTENT_LANGUAGES: ProjectContentLanguages = {
  video: { ...DEFAULT_CONTENT_LANGUAGE_SPEC },
  carousel: { ...DEFAULT_CONTENT_LANGUAGE_SPEC },
  textPost: { ...DEFAULT_CONTENT_LANGUAGE_SPEC },
};

export type ContentLanguageFormat = "video" | "carousel" | "textPost";

/** Resolves a language entry by BCP-47 code (case-insensitive, supports "hi-Latn" / "zh" aliases). */
export function findContentLanguage(code: string | null | undefined): ContentLanguageOption | undefined {
  const c = (code ?? "").trim().toLowerCase();
  if (!c) return undefined;
  if (c === "hi-latn" || c === "hinglish") return CONTENT_LANGUAGES.find((l) => l.code === "hi");
  if (c === "tenglish" || c === "te-latn") return CONTENT_LANGUAGES.find((l) => l.code === "te");
  if (c === "tanglish" || c === "ta-latn") return CONTENT_LANGUAGES.find((l) => l.code === "ta");
  if (c === "marathilish" || c === "mr-latn") return CONTENT_LANGUAGES.find((l) => l.code === "mr");
  if (c === "manglish" || c === "ml-latn") return CONTENT_LANGUAGES.find((l) => l.code === "ml");
  if (c === "kanglish" || c === "kn-latn") return CONTENT_LANGUAGES.find((l) => l.code === "kn");
  if (c === "benglish" || c === "bn-latn") return CONTENT_LANGUAGES.find((l) => l.code === "bn");
  if (c === "gujlish" || c === "gu-latn") return CONTENT_LANGUAGES.find((l) => l.code === "gu");
  if (c === "punglish" || c === "pa-latn") return CONTENT_LANGUAGES.find((l) => l.code === "pa");
  if (c === "urdish" || c === "ur-latn") return CONTENT_LANGUAGES.find((l) => l.code === "ur");
  if (c === "zh") return CONTENT_LANGUAGES.find((l) => l.code === "zh-Hans");
  if (c === "tl") return CONTENT_LANGUAGES.find((l) => l.code === "fil");
  return CONTENT_LANGUAGES.find((l) => l.code.toLowerCase() === c);
}

const ROMAN_ALIAS_CODES = new Set([
  "hi-latn", "hinglish",
  "te-latn", "tenglish",
  "ta-latn", "tanglish",
  "mr-latn", "marathilish",
  "ml-latn", "manglish",
  "kn-latn", "kanglish",
  "bn-latn", "benglish",
  "gu-latn", "gujlish",
  "pa-latn", "punglish",
  "ur-latn", "urdish",
]);

function effectiveScriptModeForSpec(spec: ContentLanguageSpec): ContentLanguageSpec["scriptMode"] {
  const code = (spec.code ?? "").trim().toLowerCase();
  if (ROMAN_ALIAS_CODES.has(code) || code.endsWith("-latn")) {
    return spec.scriptMode === "roman_only" ? "roman_only" : "roman_mix";
  }
  return spec.scriptMode;
}

/** Human-readable display label (e.g. "Hinglish", "Tenglish", "Hindi (हिन्दी)", "French (Français)"). */
export function formatContentLanguageLabel(spec: ContentLanguageSpec | null | undefined): string {
  const s = spec ?? DEFAULT_CONTENT_LANGUAGE_SPEC;
  const mode = effectiveScriptModeForSpec(s);
  if (s.code === "custom" && s.customName?.trim()) {
    return mode === "roman_mix" ? `${s.customName.trim()} (Roman Mix)` : s.customName.trim();
  }
  const entry = findContentLanguage(s.code);
  if (!entry) return s.customName?.trim() || s.code || "English";
  if (s.code.toLowerCase() === "en") return "English";
  if (mode === "roman_mix") return entry.mixLabel ?? `${entry.name} + English`;
  if (mode === "roman_only") return `${entry.name} (Roman)`;
  return entry.nativeName && entry.nativeName !== entry.name
    ? `${entry.name} (${entry.nativeName})`
    : entry.name;
}

/** True only when the rendered output itself is right-to-left (Arabic/Urdu/Persian/Hebrew/Sindhi in native script). */
export function isContentLanguageRtl(spec: ContentLanguageSpec | null | undefined): boolean {
  if (!spec) return false;
  if (spec.scriptMode !== "native") return false;
  return findContentLanguage(spec.code)?.rtl ?? false;
}

/** Natural speaking WPM for teleprompter & script duration estimates. */
export function spokenWpmForLanguage(spec: ContentLanguageSpec | null | undefined): number {
  if (!spec) return 150;
  const entry = findContentLanguage(spec.code);
  if (!entry) return 130;
  if (spec.scriptMode === "roman_mix") return Math.round((entry.spokenWpm + 150) / 2);
  return entry.spokenWpm;
}

/** Safely parses BrandVoiceProfile.metadata.contentLanguages (handles missing or legacy fields). */
export function parseProjectContentLanguages(raw: unknown): ProjectContentLanguages {
  if (!raw || typeof raw !== "object") return { ...DEFAULT_PROJECT_CONTENT_LANGUAGES };
  const obj = raw as Record<string, unknown>;
  const safeOne = (v: unknown): ContentLanguageSpec => {
    const parsed = ContentLanguageSpecSchema.safeParse(v);
    if (!parsed.success) return { ...DEFAULT_CONTENT_LANGUAGE_SPEC };
    return parsed.data;
  };
  return {
    video: safeOne(obj.video),
    carousel: safeOne(obj.carousel),
    textPost: safeOne(obj.textPost),
  };
}

/**
 * Generates the strict, non-hardcoded LLM language directive injected into every AI generation/rewrite prompt.
 */
export function buildLanguageDirectiveText(
  spec: ContentLanguageSpec | null | undefined,
  opts?: { format?: ContentLanguageFormat }
): string {
  const s = spec ?? DEFAULT_CONTENT_LANGUAGE_SPEC;
  const mode = effectiveScriptModeForSpec(s);
  const entry = findContentLanguage(s.code);
  const langName = s.code === "custom" ? (s.customName?.trim() || "the requested language") : (entry?.name ?? s.code);
  const isEnglish = s.code.toLowerCase() === "en" && mode === "native" && !s.customName?.trim();
  const formatHint =
    opts?.format === "video"
      ? "spoken teleprompter-ready rhythm (natural pauses, conversational phrasing)"
      : opts?.format === "carousel"
      ? "crisp, scannable slide headlines and short body lines"
      : "clear, engaging social media writing";

  if (isEnglish && !s.customStyle?.trim()) {
    return `OUTPUT LANGUAGE: Write naturally in clear English (${formatHint}). Keep all JSON keys in English.`;
  }

  const lines: string[] = [];
  if (mode === "roman_mix" && s.code.toLowerCase() !== "en") {
    const mixName = entry?.mixLabel ?? `${langName}-English mix`;
    const density =
      s.englishMixLevel === "light"
        ? "mostly " + langName + " phrasing (~80%) with key tech/brand terms in English (~20%)"
        : s.englishMixLevel === "heavy"
        ? "natural heavy English mixing (~50% English, ~50% " + langName + " conversational connectors & hooks)"
        : "balanced natural code-switching (~65% " + langName + ", ~35% crisp English business/tech terms)";
    lines.push(`OUTPUT LANGUAGE: ${mixName} (${langName} written in ENGLISH/ROMAN letters mixed naturally with English).`);
    lines.push(`SCRIPT RULE: STRICTLY use ASCII Latin/Roman letters ONLY. NEVER output ${entry?.nativeName ?? langName} native Unicode characters or Devanagari/Indic/Arabic glyphs inside the generated copy.`);
    lines.push(`CODE-MIX DENSITY: Use ${density}. Think and phrase directly like a fluent native speaker talking on camera — DO NOT translate word-for-word from English.`);
    if (entry?.romanMixExample) lines.push(`STYLE REFERENCE ONLY (do not copy): "${entry.romanMixExample}"`);
  } else if (mode === "roman_only" && s.code.toLowerCase() !== "en") {
    lines.push(`OUTPUT LANGUAGE: ${langName} transliterated in ROMAN/ENGLISH letters ONLY (no native Unicode script, minimal English borrowing).`);
    lines.push(`SCRIPT RULE: STRICTLY use Latin/Roman characters ONLY so any creator can read it smoothly off a teleprompter.`);
  } else {
    const native = entry?.nativeName ? ` (${entry.nativeName})` : "";
    lines.push(`OUTPUT LANGUAGE: ${langName}${native} in its NATIVE script.`);
    lines.push(`SCRIPT RULE: Write authentically in native ${langName} script — think directly in ${langName} for hooks and idioms (never robotic literal translation). Keep brand names, @handles, URLs, acronyms (AI, SaaS, ROAS, CRM), and JSON keys in English.`);
  }

  lines.push(`DELIVERY STYLE: Match ${formatHint}. Keep JSON field names/keys strictly in English exactly as requested.`);
  if (s.customStyle?.trim()) {
    lines.push(`USER LANGUAGE/DIALECT PREFERENCE: ${s.customStyle.trim().slice(0, 160)}`);
  }
  return lines.join("\n");
}
