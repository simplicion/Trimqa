/**
 * CLI converter: turns a CaptionCat ECS JSON file (MIT, Copyright 2026 Shikhar Srivastava)
 * into a validated 180 Social Studio CaptionStyleV2 preset JSON.
 *
 * Usage:
 *   npx tsx scripts/import-captioncat-preset.ts <path-or-url> [--id CC_CUSTOM] [--name "Custom Look"]
 */
import { readFileSync } from "node:fs";
import { convertCaptionCatPresetToV2 } from "../packages/video-contracts/src/captioncat-importer";

async function main() {
  const args = process.argv.slice(2);
  const src = args.find((a) => !a.startsWith("--"));
  if (!src) {
    console.error("Usage: npx tsx scripts/import-captioncat-preset.ts <file.json|https://...> [--id ID] [--name NAME]");
    process.exit(1);
  }
  const flag = (name: string) => {
    const idx = args.indexOf(name);
    return idx >= 0 && idx + 1 < args.length ? args[idx + 1] : undefined;
  };

  let rawText: string;
  if (/^https:\/\//i.test(src)) {
    const res = await fetch(src, { signal: AbortSignal.timeout(15_000) });
    if (!res.ok) throw new Error(`Failed to fetch ${src}: HTTP ${res.status}`);
    rawText = await res.text();
  } else {
    rawText = readFileSync(src, "utf8");
  }

  const result = convertCaptionCatPresetToV2(JSON.parse(rawText), {
    overrideId: flag("--id"),
    overrideName: flag("--name"),
  });

  if (result.warnings.length > 0) {
    console.error("Warnings:", result.warnings);
  }
  console.log(JSON.stringify(result, null, 2));
}

main().catch((err) => {
  console.error(err?.message || err);
  process.exit(1);
});
