import {
  CONTENT_LANGUAGES,
  DEFAULT_CONTENT_LANGUAGE_SPEC,
  buildLanguageDirectiveText,
  findContentLanguage,
  parseProjectContentLanguages,
  type ContentLanguageFormat,
  type ContentLanguageSpec,
  type ProjectContentLanguages,
} from "@workspace/video-contracts";

/**
 * Extracts per-format `contentLanguages` from a `BrandVoiceProfile` row (stored inside `metadata.contentLanguages`).
 * Safe against missing rows, null metadata, or legacy projects — always defaults cleanly to English.
 */
export function getProjectContentLanguages(profile: any): ProjectContentLanguages {
  const meta = profile?.metadata && typeof profile.metadata === "object" ? profile.metadata : null;
  return parseProjectContentLanguages(meta?.contentLanguages);
}

/**
 * Returns the resolved output language for one format (`video`, `carousel`, or `textPost`).
 * An explicit per-request override wins over the project default.
 */
export function resolveOutputLanguage(
  profile: any,
  format: ContentLanguageFormat,
  override?: ContentLanguageSpec | null
): ContentLanguageSpec {
  if (override && override.code) return override;
  const all = getProjectContentLanguages(profile);
  return all[format] ?? { ...DEFAULT_CONTENT_LANGUAGE_SPEC };
}

/**
 * Formats the strict prompt block instructing any AI generator or rewriter which language & script to output.
 */
export function buildLanguageDirective(
  spec: ContentLanguageSpec | null | undefined,
  format?: ContentLanguageFormat
): string {
  return buildLanguageDirectiveText(spec ?? DEFAULT_CONTENT_LANGUAGE_SPEC, { format });
}

/**
 * Lightweight natural-language hint detector so even if a user types "convert this to Tenglish" inside the
 * free-text AI command bar without opening a dropdown, we reinforce strict script/code-mix rules.
 */
export function detectLanguageFromInstruction(instruction: string): ContentLanguageSpec | null {
  const text = (instruction || "").toLowerCase();
  if (!text.trim()) return null;

  const mixAliases: Array<[RegExp, string]> = [
    [/\bhinglish\b|\bhindi\s*\+?\s*english\b|\bhindi\s+in\s+english\s+(letters|script)\b/, "hi"],
    [/\btenglish\b|\btelugu\s*\+?\s*english\b|\btelugu\s+in\s+english\s+(letters|script)\b/, "te"],
    [/\btanglish\b|\btamil\s*\+?\s*english\b|\btamil\s+in\s+english\s+(letters|script)\b/, "ta"],
    [/\bmarathilish\b|\bmarathi\s*\+?\s*english\b|\bmarathi\s+in\s+english\s+(letters|script)\b/, "mr"],
    [/\bmanglish\b|\bmalayalam\s*\+?\s*english\b/, "ml"],
    [/\bkanglish\b|\bkannada\s*\+?\s*english\b/, "kn"],
    [/\bbenglish\b|\bbengali\s*\+?\s*english\b/, "bn"],
    [/\bgujlish\b|\bgujarati\s*\+?\s*english\b/, "gu"],
    [/\bpunglish\b|\bpunjabi\s*\+?\s*english\b/, "pa"],
    [/\burdish\b|\burdu\s*\+?\s*english\b/, "ur"],
    [/\bspanglish\b/, "es"],
    [/\bfranglais\b/, "fr"],
  ];
  for (const [re, code] of mixAliases) {
    if (re.test(text)) {
      return { code, scriptMode: "roman_mix", englishMixLevel: "balanced" };
    }
  }

  const nativeMatch = text.match(
    /\b(?:to|in|into)\s+(english|hindi|marathi|telugu|tamil|kannada|malayalam|bengali|gujarati|punjabi|urdu|odia|assamese|nepali|spanish|french|german|portuguese|italian|dutch|arabic|japanese|korean|chinese|russian|turkish|indonesian|malay|vietnamese|thai)\b/
  );
  if (nativeMatch) {
    const targetName = nativeMatch[1].toLowerCase();
    const entry =
      findContentLanguage(targetName) ??
      CONTENT_LANGUAGES.find((l) => l.name.toLowerCase().startsWith(targetName));
    if (entry) {
      const wantsRoman = /\b(roman|english letters|latin|transliterat)\b/.test(text);
      return {
        code: entry.code,
        scriptMode: wantsRoman ? "roman_mix" : "native",
        englishMixLevel: "balanced",
      };
    }
  }
  return null;
}

