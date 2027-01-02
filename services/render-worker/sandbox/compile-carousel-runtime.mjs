#!/usr/bin/env node
/**
 * Build-time compiler for @trimqa/carousel-runtime (/opt/carousel-runtime).
 * Generates package.json, typed .d.ts stubs, and ESM barrel exports around carousel-runtime.mjs
 * so sandbox CLI agents & scripts can cleanly `import { buildCompiledCarouselDeck } from '@trimqa/carousel-runtime'`.
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const targetDir = path.resolve(process.env.CAROUSEL_RUNTIME_OUT || '/opt/carousel-runtime');
const srcRuntime = path.join(__dirname, 'carousel-runtime.mjs');

fs.mkdirSync(targetDir, { recursive: true });
if (fs.existsSync(srcRuntime) && path.resolve(path.join(targetDir, 'carousel-runtime.mjs')) !== path.resolve(srcRuntime)) {
    fs.copyFileSync(srcRuntime, path.join(targetDir, 'carousel-runtime.mjs'));
}

fs.writeFileSync(
    path.join(targetDir, 'package.json'),
    JSON.stringify(
        {
            name: '@trimqa/carousel-runtime',
            version: '1.0.0',
            type: 'module',
            main: './carousel-runtime.mjs',
            types: './index.d.ts',
            exports: {
                '.': {
                    types: './index.d.ts',
                    default: './carousel-runtime.mjs',
                },
            },
        },
        null,
        2,
    ) + '\n',
    'utf8',
);

fs.writeFileSync(
    path.join(targetDir, 'index.d.ts'),
    `export type CarouselArchetype =
  | 'business_colorblock_cutout'
  | 'scrapbook_collage_panoramic'
  | 'editorial_bold'
  | 'tweet_thread_cards'
  | 'comparison_split'
  | 'stat_impact_cover'
  | 'dark_gradient_minimal'
  | 'quote_typographic'
  | 'checklist_blueprint'
  | 'product_spotlight'
  | 'custom_html';

export interface CompiledCarouselSlide {
  html: string;
  headline: string;
  body: string;
  ctaLabel?: string;
  layout?: string;
}

export interface CompiledCarouselDeck {
  globalCss: string;
  slides: CompiledCarouselSlide[];
  panoramicSpreads: Array<{ leftIndex: number; html: string; css?: string }>;
}

export function escapeCarouselHtml(raw: unknown): string;
export function renderInlineCarouselIcon(
  name: 'sparkles' | 'target' | 'layers' | 'chart' | 'check' | 'arrow',
  color: string,
  size?: number,
): string;
export function buildCompiledCarouselDeck(params?: {
  archetypeKey?: CarouselArchetype | string;
  slideCount?: number;
  format?: 'portrait' | 'square';
  brandName?: string;
  handle?: string;
  tokens?: Record<string, unknown>;
  accentColor?: string;
  secondaryColor?: string;
  stockAssets?: Array<{ containerPath?: string }>;
  usePanoramic?: boolean;
  planSlides?: Array<{ headline: string; body?: string; bullets?: string[]; role?: string; iconName?: string; highlightPhrase?: string }>;
  customHtmlTemplate?: string | null;
  customCssTemplate?: string | null;
}): CompiledCarouselDeck | null;
`,
    'utf8',
);

console.log('[compile-carousel-runtime] built @trimqa/carousel-runtime ->', targetDir);
