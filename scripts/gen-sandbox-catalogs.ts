/**
 * Generates sandbox TypeScript catalogs directly from canonical sources so the
 * Remotion render sandbox & CLI agents stay 100% in sync with:
 *   1) 52 Caption V2 templates (packages/video-contracts/src/caption-templates.ts)
 *   2) 20 Pro 2D Aesthetic Themes (apps/frontend/lib/core/native_engine/pro_templates_catalog.dart)
 *
 * Run: npx tsx scripts/gen-sandbox-catalogs.ts
 */
import { readFileSync, writeFileSync } from "node:fs";
import { resolve } from "node:path";
import {
  CAPTION_FONT_ALLOWLIST,
  CAPTION_TEMPLATES,
  LEGACY_CAPTION_TEMPLATE_IDS,
  mobileCaptionStyleFromV2,
} from "../packages/video-contracts/src/caption-templates";
import { CAPTION_STOP_WORDS } from "../packages/video-contracts/src/caption-emphasis";

const CAPTION_OUT = resolve(
  __dirname,
  "../services/render-worker/sandbox/template-remotion/src/lib/captionTemplates.ts"
);
const PRO_THEMES_SRC = resolve(
  __dirname,
  "../apps/frontend/lib/core/native_engine/pro_templates_catalog.dart"
);
const PRO_THEMES_OUT = resolve(
  __dirname,
  "../services/render-worker/sandbox/template-remotion/src/lib/proTemplatesCatalog.ts"
);

function generateCaptionTemplatesTs(): string {
  const templatesPayload = CAPTION_TEMPLATES.map((t) => ({
    id: t.id,
    name: t.name,
    description: t.description,
    bestFor: [...t.bestFor],
    mood: t.mood,
    energy: t.energy,
    editable: [...t.editable],
    legacyIds: [...t.legacyIds],
    aliases: [...t.aliases],
    styleV2: t.styleV2,
    legacyStyle: mobileCaptionStyleFromV2(t.styleV2, t.id),
  }));

  const fonts = Object.keys(CAPTION_FONT_ALLOWLIST);
  const stopWords: Record<string, string[]> = {};
  for (const [k, set] of Object.entries(CAPTION_STOP_WORDS)) {
    stopWords[k] = Array.from(set);
  }

  return `// GENERATED FILE — DO NOT EDIT MANUALLY.
// Synced via: npx tsx scripts/gen-sandbox-catalogs.ts
// Sources: packages/video-contracts/src/caption-templates.ts & caption-emphasis.ts

export interface SandboxCaptionTemplate {
  id: string;
  name: string;
  description: string;
  bestFor: string[];
  mood: string;
  energy: number;
  editable: string[];
  legacyIds: string[];
  aliases: string[];
  styleV2: any;
  legacyStyle: Record<string, any>;
}

export const CAPTION_FONT_FAMILIES: readonly string[] = ${JSON.stringify(fonts, null, 2)};

export const CAPTION_TEMPLATES_52: readonly SandboxCaptionTemplate[] = ${JSON.stringify(
    templatesPayload,
    null,
    2
  )};

export const LEGACY_CAPTION_TEMPLATE_MAP: Record<string, string> = ${JSON.stringify(
    LEGACY_CAPTION_TEMPLATE_IDS,
    null,
    2
  )};

export const CAPTION_STOP_WORD_LISTS: Record<string, string[]> = ${JSON.stringify(
    stopWords
  )};

export const MONEY_EMPHASIS_WORDS = new Set([
  'dollar', 'dollars', 'million', 'millions', 'billion', 'billions', 'crore', 'crores',
  'lakh', 'lakhs', 'money', 'profit', 'profits', 'revenue', 'wealth', 'salary',
  'investment', 'invest', 'billionaire', 'millionaire', 'paisa', 'paise', 'rupee',
  'rupees', 'income', 'earning', 'earnings', 'sales', 'roas', 'roi', 'cash', 'price',
  'fayda', 'kamai', 'dabbu',
]);

export const WARNING_EMPHASIS_WORDS = new Set([
  'danger', 'dangerous', 'warning', 'mistake', 'mistakes', 'failure', 'fail', 'ruined',
  'illegal', 'banned', 'scam', 'trap', 'avoid', 'stop', 'never', 'wrong', 'loss',
  'galti', 'nuksan', 'khatra', 'ban', 'blocked',
]);

export const AUTO_EMOJI_MAP: Record<string, string> = {
  money: '💰', cash: '💵', profit: '📈', profits: '📈', revenue: '💰', salary: '💵',
  crore: '💰', crores: '💰', lakh: '💰', lakhs: '💰', million: '🚀', billion: '🚀',
  paisa: '💰', paise: '💰', kamai: '💰', growth: '📈', grow: '📈', scale: '🚀',
  viral: '🔥', fire: '🔥', insane: '🔥', crazy: '🤯', mind: '🧠', brain: '🧠',
  secret: '🤫', hack: '⚡', fast: '⚡', speed: '⚡', quick: '⚡', power: '💪',
  mistake: '⚠️', mistakes: '⚠️', warning: '⚠️', danger: '🚨', galti: '⚠️', stop: '🛑',
  banned: '🚫', ban: '🚫', illegal: '🚫', scam: '🚨', loss: '📉', nuksan: '📉',
  idea: '💡', tip: '💡', tips: '💡', trick: '✨', free: '🎁', gift: '🎁',
  time: '⏱️', minute: '⏱️', minutes: '⏱️', hour: '⏳', hours: '⏳', daily: '📅',
  win: '🏆', best: '🏆', top: '🔝', goal: '🎯', focus: '🎯', target: '🎯',
  love: '❤️', heart: '❤️', happy: '😊', smile: '😊', super: '🔥', bro: '👊',
  video: '🎬', reel: '🎬', reels: '🎬', camera: '📸', shoot: '🎥', edit: '✂️',
  ai: '🤖', app: '📱', phone: '📱', mobile: '📱', youtube: '▶️', instagram: '📸',
  check: '✅', done: '✅', right: '✅', easy: '✅', step: '👉', link: '🔗',
  book: '📚', learn: '📚', study: '📚', work: '💼', business: '💼', founder: '🚀',
  lock: '🔒', trust: '🤝', team: '👥', brand: '✨', fayda: '✅', khatra: '🚨',
};

export function resolveCaptionTemplate(idOrAlias?: string | null): SandboxCaptionTemplate {
  const raw = String(idOrAlias || '').trim();
  if (!raw) return CAPTION_TEMPLATES_52[0];
  const canonical = LEGACY_CAPTION_TEMPLATE_MAP[raw] || raw;
  const exact = CAPTION_TEMPLATES_52.find((t) => t.id === canonical);
  if (exact) return exact;
  const lower = canonical.toLowerCase();
  const byNameOrAlias = CAPTION_TEMPLATES_52.find(
    (t) =>
      t.id.toLowerCase() === lower ||
      t.name.toLowerCase() === lower ||
      t.aliases.some((a) => a === lower || lower.includes(a))
  );
  return byNameOrAlias || CAPTION_TEMPLATES_52[0];
}
`;
}

function extractDartProThemes(): string {
  const src = readFileSync(PRO_THEMES_SRC, "utf8");
  const blocks = src.split("ProTemplate2D(").slice(1);
  const strFields = [
    "id", "name", "category", "subtitle", "bg", "surface", "surfaceBorder",
    "ink", "inkMuted", "accent", "accentContrast", "captionPillBg", "captionText",
    "fontDisplay", "fontBody", "fontMono", "backdropMode", "defaultEasing",
    "bgmMood", "sfxProfile", "promptDirectives",
  ];
  const numFields = ["cardRadiusPx", "borderWidthPx", "bgmBpm"];
  const parsed: Record<string, unknown>[] = [];

  for (const blk of blocks) {
    if (!blk.includes("promptDirectives:")) continue;
    const item: Record<string, unknown> = {};
    for (const f of strFields) {
      const m = blk.match(new RegExp(`${f}:\\s*'([^']*(?:\\\\'[^']*)*)'`));
      if (m) item[f] = m[1].replace(/\\'/g, "'");
    }
    for (const f of numFields) {
      const m = blk.match(new RegExp(`${f}:\\s*([0-9]+(?:\\.[0-9]+)?)`));
      if (m) item[f] = Number(m[1]);
    }
    if (item.id && item.name) parsed.push(item);
  }

  return `// GENERATED FILE — DO NOT EDIT MANUALLY.
// Synced via: npx tsx scripts/gen-sandbox-catalogs.ts
// Source: apps/frontend/lib/core/native_engine/pro_templates_catalog.dart

export interface ProTemplate2DTheme {
  id: string;
  name: string;
  category: string;
  subtitle: string;
  bg: string;
  surface: string;
  surfaceBorder: string;
  ink: string;
  inkMuted: string;
  accent: string;
  accentContrast: string;
  captionPillBg: string;
  captionText: string;
  fontDisplay: string;
  fontBody: string;
  fontMono: string;
  cardRadiusPx: number;
  borderWidthPx: number;
  backdropMode: string;
  defaultEasing: string;
  bgmMood: string;
  bgmBpm: number;
  sfxProfile: string;
  promptDirectives: string;
}

export const PRO_TEMPLATES_2D: readonly ProTemplate2DTheme[] = ${JSON.stringify(
    parsed,
    null,
    2
  )};

export function getProTemplate2D(idOrName?: string | null): ProTemplate2DTheme {
  const raw = String(idOrName || '').trim().toLowerCase();
  if (!raw) return PRO_TEMPLATES_2D[0];
  return (
    PRO_TEMPLATES_2D.find(
      (t) => t.id.toLowerCase() === raw || t.name.toLowerCase() === raw
    ) || PRO_TEMPLATES_2D[0]
  );
}
`;
}

writeFileSync(CAPTION_OUT, generateCaptionTemplatesTs(), "utf8");
console.log(`Wrote ${CAPTION_OUT} (${CAPTION_TEMPLATES.length} templates)`);

const proContent = extractDartProThemes();
writeFileSync(PRO_THEMES_OUT, proContent, "utf8");
const themeCount = (proContent.match(/"id":/g) || []).length;
console.log(`Wrote ${PRO_THEMES_OUT} (${themeCount} themes)`);
