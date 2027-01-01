import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  CONTENT_LANGUAGES,
  DEFAULT_PROJECT_CONTENT_LANGUAGES,
  buildLanguageDirectiveText,
  findContentLanguage,
  formatContentLanguageLabel,
  isContentLanguageRtl,
  parseProjectContentLanguages,
  spokenWpmForLanguage,
} from "../src/content-languages";
import {
  CAROUSEL_DESIGN_PRESETS,
  CAROUSEL_ICON_KEYS,
  contrastRatioHex,
  detectCarouselPromptColors,
  ensureReadableCarouselPalette,
  resolveCarouselBrandPolicy,
} from "../src/carousel-design.schema";
import { RepurposeRequestSchema } from "../src/shared-content.schema";
import {
  DART_CONTENT_LANGUAGES_PATH,
  renderContentLanguagesDart,
} from "../scripts/gen-content-languages-dart";

test("CONTENT_LANGUAGES covers 65+ global & all scheduled Indian languages uniquely", () => {
  assert.ok(CONTENT_LANGUAGES.length >= 65, `expected >= 65 languages, got ${CONTENT_LANGUAGES.length}`);
  const codes = CONTENT_LANGUAGES.map((l) => l.code.toLowerCase());
  assert.equal(new Set(codes).size, codes.length, "duplicate language codes found");
  for (const required of [
    "en", "hi", "mr", "te", "ta", "kn", "ml", "bn", "gu", "pa", "ur", "or", "as",
    "ne", "sd", "ks", "kok", "mai", "bho", "doi", "mni", "sat", "sa", "brx",
    "es", "fr", "de", "pt", "it", "nl", "ar", "ja", "ko", "zh-Hans", "ru", "tr", "vi", "th",
  ]) {
    assert.ok(findContentLanguage(required), `missing ${required}`);
  }
});

test("Roman-mix aliases resolve cleanly (Hinglish, Tenglish, Marathilish, Tanglish, etc.)", () => {
  assert.equal(findContentLanguage("hinglish")?.code, "hi");
  assert.equal(findContentLanguage("tenglish")?.code, "te");
  assert.equal(findContentLanguage("tanglish")?.code, "ta");
  assert.equal(findContentLanguage("marathilish")?.code, "mr");
  assert.equal(findContentLanguage("manglish")?.code, "ml");
  assert.equal(findContentLanguage("zh")?.code, "zh-Hans");
  assert.equal(formatContentLanguageLabel({ code: "hi", scriptMode: "roman_mix", englishMixLevel: "balanced" }), "Hinglish");
  assert.equal(formatContentLanguageLabel({ code: "te", scriptMode: "roman_mix", englishMixLevel: "balanced" }), "Tenglish");
  assert.equal(formatContentLanguageLabel({ code: "mr", scriptMode: "roman_mix", englishMixLevel: "balanced" }), "Marathilish");
  assert.equal(formatContentLanguageLabel({ code: "hi", scriptMode: "native", englishMixLevel: "balanced" }), "Hindi (हिन्दी)");
  assert.equal(formatContentLanguageLabel({ code: "custom", customName: "Hyderabad Deccani", scriptMode: "roman_mix", englishMixLevel: "heavy" }), "Hyderabad Deccani (Roman Mix)");
});

test("buildLanguageDirectiveText strictly separates native, roman_mix, and custom dialects", () => {
  const tenglish = buildLanguageDirectiveText(
    { code: "te", scriptMode: "roman_mix", englishMixLevel: "balanced", customStyle: "Keep tech terms in English" },
    { format: "video" }
  );
  assert.match(tenglish, /Tenglish/);
  assert.match(tenglish, /ASCII Latin\/Roman letters ONLY/);
  assert.match(tenglish, /Keep tech terms in English/);

  const marathiNative = buildLanguageDirectiveText(
    { code: "mr", scriptMode: "native", englishMixLevel: "balanced" },
    { format: "carousel" }
  );
  assert.match(marathiNative, /Marathi/);
  assert.match(marathiNative, /NATIVE script/);

  const fr = buildLanguageDirectiveText({ code: "fr", scriptMode: "native", englishMixLevel: "balanced" });
  assert.match(fr, /French/);
  assert.match(fr, /NATIVE script/);
});

test("RTL, spoken WPM, and safe project parsing defaults", () => {
  assert.equal(isContentLanguageRtl({ code: "ar", scriptMode: "native", englishMixLevel: "balanced" }), true);
  assert.equal(isContentLanguageRtl({ code: "ur", scriptMode: "native", englishMixLevel: "balanced" }), true);
  assert.equal(isContentLanguageRtl({ code: "ur", scriptMode: "roman_mix", englishMixLevel: "balanced" }), false);
  assert.equal(isContentLanguageRtl({ code: "hi", scriptMode: "native", englishMixLevel: "balanced" }), false);
  assert.ok(spokenWpmForLanguage({ code: "te", scriptMode: "native", englishMixLevel: "balanced" }) < 150);
  assert.deepEqual(parseProjectContentLanguages(null), DEFAULT_PROJECT_CONTENT_LANGUAGES);
  const parsed = parseProjectContentLanguages({
    video: { code: "hi", scriptMode: "roman_mix", englishMixLevel: "balanced" },
    carousel: { code: "en", scriptMode: "native" },
    textPost: "bad-value",
  });
  assert.equal(parsed.video.code, "hi");
  assert.equal(parsed.video.scriptMode, "roman_mix");
  assert.equal(parsed.carousel.code, "en");
  assert.equal(parsed.textPost.code, "en");
});

test("RepurposeRequestSchema defaults topicMode to keep_original", () => {
  const res = RepurposeRequestSchema.parse({ targetFormat: "carousel" });
  assert.equal(res.topicMode, "keep_original");
});

test("All carousel presets pass WCAG AA (>= 4.5:1) on both background & surface, and ensureReadableCarouselPalette fixes bad ink", () => {
  for (const preset of CAROUSEL_DESIGN_PRESETS) {
    assert.ok(contrastRatioHex(preset.palette.background, preset.palette.ink) >= 4.5, `${preset.presetId} bg contrast`);
    assert.ok(contrastRatioHex(preset.palette.surface, preset.palette.ink) >= 4.5, `${preset.presetId} surface contrast`);
    for (const ic of preset.slideIcons) {
      assert.ok(CAROUSEL_ICON_KEYS.includes(ic), `unknown icon ${ic}`);
    }
  }
  const fixed = ensureReadableCarouselPalette({
    background: "#111111",
    surface: "#18181B",
    ink: "#222222", // unreadable dark-on-dark
    accent: "#0066FF",
  });
  assert.ok(contrastRatioHex(fixed.surface, fixed.ink) >= 4.5);
  assert.ok(contrastRatioHex(fixed.background, fixed.ink) >= 4.5);
});

test("Dart content_languages_data.dart matches TS source exactly", () => {
  const onDisk = readFileSync(DART_CONTENT_LANGUAGES_PATH, "utf8").replace(/\r\n/g, "\n");
  assert.equal(onDisk, renderContentLanguagesDart());
  for (const l of CONTENT_LANGUAGES) {
    assert.ok(onDisk.includes(`code: '${l.code}'`), l.code);
  }
});

test("resolveCarouselBrandPolicy enforces template > prompt color > brand identity precedence", () => {
  const tplWins = resolveCarouselBrandPolicy({
    templateSelected: true,
    useBrandIdentity: true,
    prompt: "Startup hiring lessons",
    brandPrimaryHex: "#4F46E5",
    brandSecondaryHex: "#06B6D4",
  });
  assert.equal(tplWins.colorSource, "template");
  assert.equal(tplWins.applyBrandColors, false);

  const promptWins = resolveCarouselBrandPolicy({
    templateSelected: false,
    useBrandIdentity: true,
    prompt: "Editorial cards with emerald green accent",
    brandPrimaryHex: "#4F46E5",
    brandSecondaryHex: "#06B6D4",
  });
  assert.equal(promptWins.colorSource, "prompt");
  assert.equal(promptWins.applyBrandColors, false);
  assert.equal(promptWins.accentHex, "#10B981");

  const brandWins = resolveCarouselBrandPolicy({
    templateSelected: false,
    useBrandIdentity: true,
    prompt: "5 founder mistakes to avoid this quarter",
    brandPrimaryHex: "#4F46E5",
    brandSecondaryHex: "#06B6D4",
  });
  assert.equal(brandWins.colorSource, "brand");
  assert.equal(brandWins.applyBrandColors, true);
  assert.equal(brandWins.accentHex, "#4F46E5");
  assert.equal(brandWins.secondaryHex, "#06B6D4");
  assert.equal(brandWins.applyBrandLanguage, true);

  const optOut = resolveCarouselBrandPolicy({
    templateSelected: false,
    useBrandIdentity: false,
    prompt: "5 founder mistakes",
    brandPrimaryHex: "#4F46E5",
    brandSecondaryHex: "#06B6D4",
  });
  assert.equal(optOut.colorSource, "neutral");
  assert.equal(optOut.applyBrandColors, false);
  assert.equal(optOut.applyBrandLanguage, false);
  assert.equal(detectCarouselPromptColors("Use #FF5500 accent").accentHex, "#FF5500");
});
