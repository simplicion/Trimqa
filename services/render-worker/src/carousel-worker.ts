import crypto from 'crypto';
import fs from 'fs';
import os from 'os';
import path from 'path';
import { AgentProviderId, getProviderDisplayName, providerPriorityRank } from './adapters/types';
import { parseWorkerQuotaError } from './quota-parser';
import { uploadArtifactToR2 } from './r2-uploader';
import { SANDBOX_IMAGE, getAdapter, runDockerContainer } from './sandbox-runner';
import { decryptCredentialBundle, encryptCredentialBundle } from './vault';

const POLL_INTERVAL_MS = Math.max(1000, Number(process.env.CAROUSEL_POLL_INTERVAL_MS || 2500));
const CAROUSEL_TIMEOUT_MS = Math.max(60_000, Number(process.env.CAROUSEL_SANDBOX_TIMEOUT_MS || 6 * 60 * 1000));
const STALE_RUNNING_MS = 8 * 60 * 1000;
const MAX_CONCURRENT_CAROUSELS = Math.max(1, Number(process.env.MAX_CONCURRENT_CAROUSELS || 2));

let activeCarouselJobs = 0;

export interface HostStockAsset {
    sourceId: string;
    provider: 'pexels' | 'pixabay' | 'openverse' | 'wikimedia' | 'reference' | 'library';
    title: string;
    url: string;
    attribution: string;
    license: string;
    localFile: string;
    containerPath: string;
    width?: number;
    height?: number;
}

function isAccountQuotaActivelyExhausted(
    acc: { quotaExhaustedAt?: Date | string | null; quotaResetAt?: Date | string | null } | null | undefined,
    now: Date = new Date()
): boolean {
    if (!acc || !acc.quotaExhaustedAt) return false;
    if (!acc.quotaResetAt) return true;
    const resetMs = new Date(acc.quotaResetAt).getTime();
    return Number.isFinite(resetMs) && resetMs > now.getTime();
}

export function pickCarouselAccount(
    accounts: any[],
    excludedAccountIds: Set<string>,
    now: Date = new Date()
): any | null {
    const eligible = (accounts || []).filter(
        (a) =>
            a &&
            a.status === 'CONNECTED' &&
            !excludedAccountIds.has(String(a.id)) &&
            !isAccountQuotaActivelyExhausted(a, now)
    );
    if (eligible.length === 0) return null;
    eligible.sort((a, b) => {
        const aNever = !a.quotaExhaustedAt ? 0 : 1;
        const bNever = !b.quotaExhaustedAt ? 0 : 1;
        if (aNever !== bNever) return aNever - bNever;
        if (Boolean(a.isDefault) !== Boolean(b.isDefault)) return a.isDefault ? -1 : 1;
        return providerPriorityRank(String(a.provider)) - providerPriorityRank(String(b.provider));
    });
    return eligible[0];
}

function escapeHtml(text: string): string {
    return String(text || '')
        .replace(/&/g, '&amp;')
        .replace(/</g, '&lt;')
        .replace(/>/g, '&gt;')
        .replace(/"/g, '&quot;');
}

async function safeUpdateSession(prisma: any, id: string, data: Record<string, any>): Promise<boolean> {
    if (!prisma?.carouselRenderSession?.updateMany) return false;
    const r = await prisma.carouselRenderSession.updateMany({ where: { id }, data }).catch(() => ({ count: 0 }));
    return Number(r?.count || 0) > 0;
}

function isPublicHttpUrl(rawUrl: string): boolean {
    try {
        const u = new URL(rawUrl);
        if (u.protocol !== 'http:' && u.protocol !== 'https:') return false;
        const h = u.hostname.toLowerCase();
        if (!h || h === 'localhost' || h.endsWith('.local') || h.endsWith('.internal') || h === 'metadata.google.internal') {
            return false;
        }
        if (
            /^127\./.test(h) ||
            /^10\./.test(h) ||
            /^192\.168\./.test(h) ||
            /^169\.254\./.test(h) ||
            /^172\.(1[6-9]|2\d|3[0-1])\./.test(h) ||
            h === '0.0.0.0' ||
            h === '::1'
        ) {
            return false;
        }
        return true;
    } catch {
        return false;
    }
}

async function safeDownloadToFile(url: string, destPath: string, headers: Record<string, string> = {}): Promise<boolean> {
    if (!isPublicHttpUrl(url)) return false;
    try {
        const res = await fetch(url, {
            headers: {
                'User-Agent': 'TrimqaCarouselEngine/2.0 (+https://trimqa.simplicion.com)',
                ...headers,
            },
            signal: AbortSignal.timeout(15_000),
        });
        if (!res.ok) return false;
        const buf = Buffer.from(await res.arrayBuffer());
        if (buf.length < 256) return false;
        await fs.promises.writeFile(destPath, buf);
        return true;
    } catch {
        return false;
    }
}

/**
 * Fetches deduplicated commercial-safe stock photos on the worker host (never passing Pexels/Pixabay keys
 * inside the container) and downloads local copies into assetsDir.
 */
export async function fetchHostStockAssets(params: {
    query: string;
    count: number;
    orientation: 'portrait' | 'square';
    assetsDir: string;
    referenceUrls?: string[];
    avoidIds?: Set<string>;
}): Promise<{ stockAssets: HostStockAsset[]; referenceAssets: HostStockAsset[] }> {
    const { query, count, orientation, assetsDir, referenceUrls = [] } = params;
    const usedIds = params.avoidIds || new Set<string>();
    const stockAssets: HostStockAsset[] = [];
    const referenceAssets: HostStockAsset[] = [];

    await fs.promises.mkdir(assetsDir, { recursive: true });

    // 1. Download user reference / library assets first
    for (let i = 0; i < Math.min(referenceUrls.length, 6); i++) {
        const refUrl = String(referenceUrls[i] || '').trim();
        if (!refUrl) continue;
        const fileName = `ref-${String(i + 1).padStart(2, '0')}.png`;
        const localFile = path.join(assetsDir, fileName);
        if (await safeDownloadToFile(refUrl, localFile)) {
            referenceAssets.push({
                sourceId: `ref:${i + 1}`,
                provider: 'reference',
                title: `Reference Asset ${i + 1}`,
                url: refUrl,
                attribution: 'Creator Reference',
                license: 'User Asset',
                localFile,
                containerPath: `/workspace/assets/${fileName}`,
            });
        }
    }

    if (count <= 0) return { stockAssets, referenceAssets };

    const candidates: Array<Omit<HostStockAsset, 'localFile' | 'containerPath'>> = [];
    const q = encodeURIComponent(query.slice(0, 120) || 'modern business workspace creator');
    const pexelsKey = (process.env.PEXELS_API_KEY || '').trim();
    const pixabayKey = (process.env.PIXABAY_API_KEY || process.env.NEXT_PUBLIC_PIXABAY_API_KEY || '').trim();

    if (pexelsKey) {
        try {
            const pexRes = await fetch(
                `https://api.pexels.com/v1/search?query=${q}&per_page=${Math.min(15, count * 2)}&orientation=${orientation}`,
                { headers: { Authorization: pexelsKey }, signal: AbortSignal.timeout(10_000) }
            );
            if (pexRes.ok) {
                const json: any = await pexRes.json();
                for (const photo of json?.photos || []) {
                    const sourceId = `pexels:${photo.id}`;
                    if (usedIds.has(sourceId)) continue;
                    const srcUrl = photo?.src?.large2x || photo?.src?.large || photo?.src?.original;
                    if (!srcUrl) continue;
                    candidates.push({
                        sourceId,
                        provider: 'pexels',
                        title: String(photo.alt || query).slice(0, 120),
                        url: srcUrl,
                        attribution: `Photo by ${photo.photographer || 'Pexels Contributor'} on Pexels`,
                        license: 'Pexels License',
                        width: Number(photo.width || 1080),
                        height: Number(photo.height || 1350),
                    });
                }
            }
        } catch {
            // Fall through to Pixabay / Openverse
        }
    }

    if (candidates.length < count && pixabayKey) {
        try {
            const pixRes = await fetch(
                `https://pixabay.com/api/?key=${encodeURIComponent(pixabayKey)}&q=${q}&image_type=photo&safesearch=true&per_page=${Math.min(15, count * 2)}`,
                { signal: AbortSignal.timeout(10_000) }
            );
            if (pixRes.ok) {
                const json: any = await pixRes.json();
                for (const hit of json?.hits || []) {
                    const sourceId = `pixabay:${hit.id}`;
                    if (usedIds.has(sourceId)) continue;
                    const srcUrl = hit.largeImageURL || hit.webformatURL;
                    if (!srcUrl) continue;
                    candidates.push({
                        sourceId,
                        provider: 'pixabay',
                        title: String(hit.tags || query).slice(0, 120),
                        url: srcUrl,
                        attribution: `Photo by ${hit.user || 'Pixabay Contributor'} on Pixabay`,
                        license: 'Pixabay Content License',
                        width: Number(hit.imageWidth || 1080),
                        height: Number(hit.imageHeight || 1350),
                    });
                }
            }
        } catch {
            // Fall through to Openverse
        }
    }

    if (candidates.length < count) {
        try {
            const ovRes = await fetch(
                `https://api.openverse.org/v1/images/?q=${q}&license_type=commercial&page_size=${Math.min(12, count * 2)}`,
                {
                    headers: { 'User-Agent': 'TrimqaCarouselEngine/2.0' },
                    signal: AbortSignal.timeout(10_000),
                }
            );
            if (ovRes.ok) {
                const json: any = await ovRes.json();
                for (const item of json?.results || []) {
                    const sourceId = `openverse:${item.id}`;
                    if (usedIds.has(sourceId) || !item.url) continue;
                    candidates.push({
                        sourceId,
                        provider: 'openverse',
                        title: String(item.title || query).slice(0, 120),
                        url: item.url,
                        attribution: `${item.creator || 'Openverse Creator'} (${String(item.license || 'CC-BY').toUpperCase()})`,
                        license: String(item.license || 'CC-BY').toUpperCase(),
                        width: Number(item.width || 1080),
                        height: Number(item.height || 1350),
                    });
                }
            }
        } catch {
            // Continue with any already collected candidates
        }
    }

    let idx = 0;
    for (const c of candidates) {
        if (stockAssets.length >= count) break;
        if (usedIds.has(c.sourceId)) continue;
        usedIds.add(c.sourceId);
        idx++;
        const fileName = `stock-${String(idx).padStart(2, '0')}.jpg`;
        const localFile = path.join(assetsDir, fileName);
        if (await safeDownloadToFile(c.url, localFile)) {
            stockAssets.push({
                ...c,
                localFile,
                containerPath: `/workspace/assets/${fileName}`,
            });
        }
    }

    return { stockAssets, referenceAssets };
}

/**
 * High-craft deterministic HTML/CSS slide compiler for both offline/CLI-unavailable fallback
 * and instant previews across flagship archetypes (including Business Color-Block & Scrapbook Collage).
 */
export function buildDeterministicFallbackDeck(params: {
    topicOrPrompt: string;
    archetypeKey: string;
    slideCount: number;
    format: 'portrait' | 'square';
    brandName: string;
    handle: string;
    accentColor: string;
    secondaryColor: string;
    stockAssets: HostStockAsset[];
    usePanoramic?: boolean;
}): {
    globalCss: string;
    slides: Array<{ html: string; css?: string; headline: string; body: string; ctaLabel?: string; layout: string }>;
    panoramicSpreads: Array<{ leftIndex: number; html: string; css?: string }>;
} {
    const W = 1080;
    const H = params.format === 'square' ? 1080 : 1350;
    const count = Math.max(2, Math.min(12, Number(params.slideCount || 6)));
    const accent = /^#[0-9A-Fa-f]{6}$/.test(params.accentColor) ? params.accentColor : '#311B92';
    const lime = /^#[0-9A-Fa-f]{6}$/.test(params.secondaryColor) ? params.secondaryColor : '#B8EB48';
    const cleanTopic = String(params.topicOrPrompt || 'Creator Growth Systems')
        .replace(/^(create|make|build|design)\s+(a|an)\s+(carousel|post|deck)\s+(about|on|for)\s+/i, '')
        .trim()
        .slice(0, 72);
    const brand = escapeHtml(params.brandName || 'Trimqa');
    const handle = escapeHtml(params.handle || '@trimqa');
    const isScrapbook = params.archetypeKey === 'scrapbook_collage_panoramic';
    const isColorBlock = params.archetypeKey === 'business_colorblock_cutout';

    const globalCss = isScrapbook
        ? `
          .slide-root { background: #1d2b36; padding: 64px; font-family: 'Inter', sans-serif; color: #111827; display:flex; align-items:center; justify-content:center; }
          .sheet { width: 100%; height: 100%; background-color: #faf9f5; background-image: linear-gradient(to right, rgba(148,163,184,.22) 1px, transparent 1px), linear-gradient(to bottom, rgba(148,163,184,.22) 1px, transparent 1px); background-size: 36px 36px; border-radius: 18px; padding: 72px; position: relative; box-shadow: 0 24px 60px rgba(0,0,0,0.28); display:flex; flex-direction:column; justify-content:space-between; transform: rotate(-1.1deg); }
          .clip { position:absolute; top:-22px; left:50%; transform:translateX(-50%); width:120px; height:44px; background:#334155; border-radius:10px; border:4px solid #cbd5e1; }
          .hand-title { font-family: 'Caveat', 'Playfair Display', serif; font-size: 74px; line-height: 1.04; color:#0f172a; margin-bottom:24px; }
          .note-body { font-size: 30px; line-height: 1.48; color:#1e293b; }
          .sticky-pill { display:inline-block; background:#fde047; color:#0f172a; padding:10px 24px; border-radius:999px; font-weight:700; font-size:24px; }
        `
        : isColorBlock
        ? `
          .slide-root { background: #f8fafc; padding: 56px; font-family: 'Plus Jakarta Sans', 'Inter', sans-serif; color: #111827; display:flex; flex-direction:column; justify-content:space-between; }
          .top-pill { display:flex; align-items:center; justify-content:space-between; }
          .brand-badge { background:#eef2ff; color:${accent}; padding:10px 24px; border-radius:999px; font-weight:800; font-size:22px; }
          .page-num { background:${lime}; color:#0f172a; padding:10px 20px; border-radius:999px; font-weight:800; font-size:22px; }
          .hero-title { font-size: 64px; font-weight: 800; line-height: 1.06; letter-spacing: -0.025em; color:${accent}; }
          .hl { background:${lime}; color:#0f172a; padding: 2px 16px; border-radius: 999px; display:inline-block; }
          .card-lime { background:${lime}; border-radius:36px; padding:42px; color:#0f172a; }
          .card-purple { background:${accent}; border-radius:36px; padding:42px; color:#ffffff; }
          .footer-bar { display:flex; align-items:center; justify-content:space-between; padding-top:16px; border-top:2px solid #e2e8f0; }
          .cta-pill { background:${accent}; color:#ffffff; padding:14px 32px; border-radius:999px; font-weight:800; font-size:24px; }
        `
        : `
          .slide-root { background: #0b0f19; padding: 68px; font-family: 'Space Grotesk', 'Inter', sans-serif; color: #f8fafc; display:flex; flex-direction:column; justify-content:space-between; }
          .eyebrow { display:inline-block; background: rgba(59,130,246,0.18); color: #93c5fd; border:1px solid rgba(96,165,250,0.45); padding:10px 22px; border-radius:999px; font-size:22px; font-weight:700; }
          .h1 { font-size: 64px; font-weight: 800; line-height: 1.08; letter-spacing: -0.025em; margin-top:28px; }
          .body-box { background:#111827; border:1px solid #273244; border-radius:28px; padding:38px; font-size:30px; line-height:1.45; color:#e2e8f0; }
          .accent-cta { display:inline-block; background:${lime}; color:#0f172a; padding:16px 34px; border-radius:999px; font-weight:800; font-size:25px; }
        `;

    const slides: Array<{ html: string; css?: string; headline: string; body: string; ctaLabel?: string; layout: string }> = [];
    for (let i = 0; i < count; i++) {
        const isFirst = i === 0;
        const isLast = i === count - 1;
        const asset = params.stockAssets[i % Math.max(1, params.stockAssets.length)];
        const imgTag = asset?.containerPath
            ? `<img src="file://${asset.containerPath}" style="width:100%; height:340px; object-fit:cover; border-radius:24px; margin-bottom:24px;" />`
            : '';

        const headline = isFirst
            ? cleanTopic
            : isLast
            ? `Ready to Apply ${cleanTopic.split(' ').slice(0, 4).join(' ')}?`
            : `Step ${i}: ${cleanTopic.split(' ').slice(0, 5).join(' ')}`;

        const body = isFirst
            ? 'Swipe to break down the exact system in clean, repeatable steps.'
            : isLast
            ? `Save this deck for later and follow ${handle} for daily breakdowns.`
            : `Focus on one crisp action on Slide ${i + 1}, cut filler noise, and make the next takeaway effortless to save.`;

        let html = '';
        if (isScrapbook) {
            html = `<div class="slide-root">
              <div class="sheet">
                <div class="clip"></div>
                <div>
                  <div class="sticky-pill">${isFirst ? brand : `Slide ${i + 1} / ${count}`}</div>
                  <h1 class="hand-title" style="margin-top:24px;">${escapeHtml(headline)}</h1>
                  ${imgTag}
                  <p class="note-body">${escapeHtml(body)}</p>
                </div>
                <div style="display:flex; justify-content:space-between; align-items:center; font-size:24px; font-weight:700; color:#475569;">
                  <span>${handle}</span>
                  <span>${isLast ? 'Save & Share' : 'Swipe ->'}</span>
                </div>
              </div>
            </div>`;
        } else if (isColorBlock) {
            html = `<div class="slide-root">
              <div class="top-pill">
                <span class="brand-badge">${brand}</span>
                <span class="page-num">${i + 1} / ${count}</span>
              </div>
              <div style="margin:auto 0;">
                <h1 class="hero-title">${escapeHtml(headline)}</h1>
              </div>
              ${imgTag}
              <div class="${i % 2 === 0 ? 'card-lime' : 'card-purple'}" style="font-size:30px; line-height:1.45; font-weight:600;">
                ${escapeHtml(body)}
              </div>
              <div class="footer-bar">
                <span style="font-size:24px; font-weight:700; color:#475569;">${handle}</span>
                <span class="cta-pill">${isLast ? 'Save This Guide' : 'Swipe ->'}</span>
              </div>
            </div>`;
        } else {
            html = `<div class="slide-root">
              <div style="display:flex; justify-content:space-between; align-items:center;">
                <span class="eyebrow">${brand}</span>
                <span class="eyebrow">${i + 1} / ${count}</span>
              </div>
              <div>
                <h1 class="h1">${escapeHtml(headline)}</h1>
              </div>
              ${imgTag}
              <div class="body-box">${escapeHtml(body)}</div>
              <div style="display:flex; justify-content:space-between; align-items:center;">
                <span style="font-size:24px; color:#94a3b8;">${handle}</span>
                <span class="accent-cta">${isLast ? 'Save For Later' : 'Swipe ->'}</span>
              </div>
            </div>`;
        }

        slides.push({
            html,
            headline,
            body,
            ctaLabel: isLast ? 'Save For Later' : 'Swipe ->',
            layout: isFirst ? 'hook' : isLast ? 'cta' : 'point',
        });
    }

    const panoramicSpreads: Array<{ leftIndex: number; html: string; css?: string }> = [];
    if (params.usePanoramic && count >= 2) {
        const firstAsset = params.stockAssets[0];
        const bgImg = firstAsset?.containerPath ? `url('file://${firstAsset.containerPath}')` : 'linear-gradient(135deg,#1d2b36,#0f172a)';
        const bridgeHeadline1 = escapeHtml(slides[0]?.headline || cleanTopic);
        const bridgeHeadline2 = escapeHtml(slides[1]?.headline || 'Keep Focused');
        panoramicSpreads.push({
            leftIndex: 0,
            html: `<div style="width:${W * 2}px;height:${H}px;position:relative;display:flex;background:${bgImg} center/cover no-repeat;background-color:#1d2b36;overflow:hidden;">
              <div style="position:absolute;inset:0;background:rgba(15,23,42,0.34);"></div>
              <div style="width:${W}px;height:${H}px;padding:64px;position:relative;z-index:2;display:flex;align-items:center;justify-content:center;">
                <div class="sheet" style="transform:rotate(-2deg);">
                  <div class="clip"></div>
                  <div>
                    <div class="sticky-pill">${brand}</div>
                    <h1 class="hand-title" style="margin-top:28px;">${bridgeHeadline1}</h1>
                    <p class="note-body">${escapeHtml(slides[0]?.body || '')}</p>
                  </div>
                  <div style="display:flex;justify-content:space-between;font-size:24px;font-weight:700;color:#475569;"><span>${handle}</span><span>Swipe -></span></div>
                </div>
              </div>
              <div style="width:${W}px;height:${H}px;padding:64px;position:relative;z-index:2;display:flex;align-items:center;justify-content:center;">
                <div class="sheet" style="transform:rotate(1.2deg);">
                  <div>
                    <div class="sticky-pill">Slide 2 / ${count}</div>
                    <h1 class="hand-title" style="margin-top:28px;">${bridgeHeadline2}</h1>
                    <p class="note-body">${escapeHtml(slides[1]?.body || '')}</p>
                  </div>
                  <div style="display:flex;justify-content:space-between;font-size:24px;font-weight:700;color:#475569;"><span>${handle}</span><span>Next -></span></div>
                </div>
              </div>
              <img src="file:///workspace/assets/cutout-01.png" onerror="this.style.display='none'" style="position:absolute;left:${W - 220}px;bottom:80px;width:440px;height:440px;object-fit:contain;z-index:5;transform:rotate(-14deg);filter:drop-shadow(0 18px 28px rgba(0,0,0,0.35));" />
            </div>`,
        });
    }

    return { globalCss, slides, panoramicSpreads };
}

function buildCarouselShellScript(): string {
    return `#!/usr/bin/env bash
set -euo pipefail
mkdir -p /workspace/carousel /workspace/out /workspace/assets /tmp/.cache
export XDG_CACHE_HOME="/tmp/.cache"
export NODE_PATH="/opt/carousel-tools/node_modules"

cd /workspace/carousel
if [ "\${USE_CUTOUTS:-1}" = "1" ] && [ -s /workspace/assets/stock-01.jpg ] && [ ! -s /workspace/assets/cutout-01.png ]; then
  /usr/local/bin/carousel-cutout --input /workspace/assets/stock-01.jpg --output /workspace/assets/cutout-01.png --sticker-border || true
fi
PROMPT_FILE="/workspace/carousel_prompt.txt"
cat <<'EOF' > "$PROMPT_FILE"
You are the Trimqa Autonomous Carousel Design Swarm.
Read /workspace/CAROUSEL_REQUEST.json and all markdown skills inside /opt/carousel-skills/*.md.
Inspect /workspace/assets/manifest.json for pre-fetched stock photos and user reference screenshots.

STRICT RULES:
1. NEVER use AI image generators (no DALL-E, no FLUX). ONLY use files listed in /workspace/assets/manifest.json (and transparent PNG cutouts created via /usr/local/bin/carousel-cutout --input <src> --output <dest> [--sticker-border]) plus crisp CSS/HTML/SVG layouts.
2. Safe typography margins: >=64px side padding, >=58px Slide 1 H1, >=26px body copy, <=45 words/slide, high contrast (>=4.5:1), zero repeated adjacent layouts.
3. For \`kind = "build_template"\`:
   - Analyze every attached reference image in \`/workspace/assets/manifest.json\` (\`referenceAssets\`) visually if present, plus the prompt.
   - Output \`/workspace/out/template-bundle.json\` containing:
     {
       "name": "Template Title",
       "category": "Educational | Storyteller | Comparison | Data | Quote | Scrapbook | Product | Custom",
       "description": "Concise 1-sentence description",
       "designTokensJson": { "bg": "#...", "surface": "#...", "accent": "#...", "secondary": "#...", "headlineFont": "...", "bodyFont": "..." },
       "htmlTemplate": "<div class='slide-root'>{{HEADLINE}} {{BODY}}</div>",
       "cssTemplate": ".slide-root { ... }",
       "sampleSlides": [ /* exact 6 complete slide objects { "html": "...", "headline": "...", "body": "...", "ctaLabel": "...", "layout": "..." } */ ]
     }
   - ALSO write \`/workspace/carousel/slides-html.json\` with \`{ "globalCss": "...", "slides": sampleSlides, "panoramicSpreads": [] }\` so preview PNGs are rendered for the horizontal viewer!
4. For \`kind = "render_carousel"\` or \`kind = "regenerate_slide"\`:
   - Output \`/workspace/carousel/slides-html.json\` with:
     {
       "globalCss": "shared CSS rules",
       "slides": [ /* exact requested slideCount objects with complete self-contained HTML inside .slide-root and local file:///workspace/assets/... URLs */ ],
       "panoramicSpreads": [ /* optional { "leftIndex": 0, "html": "...", "css": "..." } when usePanoramic is true */ ]
     }
   - Keep \`slides.length\` EXACTLY equal to \`slideCount\`.

Then run:
/usr/local/bin/render-carousel-deck --input /workspace/carousel/slides-html.json --out /workspace/out --width "$CAROUSEL_WIDTH" --height "$CAROUSEL_HEIGHT" --scale 2
EOF

AGENT_EXIT=0
set +e
export CI=true
export NO_COLOR=1
export TERM=dumb
case "\${AGENT_PROVIDER:-}" in
  CLAUDE_CODE)
    claude --dangerously-skip-permissions -p "$(cat "$PROMPT_FILE")" </dev/null
    AGENT_EXIT=$?
    ;;
  ANTIGRAVITY)
    agy --no-server --dangerously-skip-permissions -p "$(cat "$PROMPT_FILE")" </dev/null
    AGENT_EXIT=$?
    ;;
  DEVIN)
    devin --permission-mode dangerous --respect-workspace-trust false -p "$(cat "$PROMPT_FILE")" </dev/null
    AGENT_EXIT=$?
    ;;
  CODEX_CLI)
    codex exec --dangerously-bypass-approvals-and-sandbox --skip-git-repo-check "$(cat "$PROMPT_FILE")" </dev/null
    AGENT_EXIT=$?
    ;;
  KILO_CODE)
    kilo run --auto "$(cat "$PROMPT_FILE")" </dev/null
    AGENT_EXIT=$?
    ;;
  GITHUB_COPILOT)
    copilot -p "$(cat "$PROMPT_FILE")" --allow-all-tools </dev/null
    AGENT_EXIT=$?
    ;;
  GEMINI_CLI)
    mkdir -p "\${HOME:-/home/renderuser}/.gemini"
    if [ ! -f "\${HOME:-/home/renderuser}/.gemini/trustedFolders.json" ]; then
      printf '{"/workspace/carousel":"TRUST_FOLDER"}\\n' > "\${HOME:-/home/renderuser}/.gemini/trustedFolders.json"
    fi
    gemini -p "$(cat "$PROMPT_FILE")" --approval-mode=yolo </dev/null
    AGENT_EXIT=$?
    ;;
  OPENCODE)
    opencode run --auto "$(cat "$PROMPT_FILE")" </dev/null
    AGENT_EXIT=$?
    ;;
  MISTRAL_VIBE)
    vibe --prompt "$(cat "$PROMPT_FILE")" --yolo </dev/null
    AGENT_EXIT=$?
    ;;
  FALLBACK_RENDER)
    AGENT_EXIT=0
    ;;
  *)
    AGENT_EXIT=2
    ;;
esac
set -e

if [ "$AGENT_EXIT" -ne 0 ]; then
  exit "$AGENT_EXIT"
fi

if [ ! -s /workspace/carousel/slides-html.json ] && [ -s /workspace/carousel/fallback-slides-html.json ]; then
  cp /workspace/carousel/fallback-slides-html.json /workspace/carousel/slides-html.json
fi

if [ ! -s /workspace/out/slide-01.png ] || [ ! -s /workspace/out/carousel.pdf ]; then
  /usr/local/bin/render-carousel-deck --input /workspace/carousel/slides-html.json --out /workspace/out --width "$CAROUSEL_WIDTH" --height "$CAROUSEL_HEIGHT" --scale 2
fi
`;
}

async function runContainerCarouselPass(params: {
    session: any;
    account: any | null;
    workspaceDir: string;
    homeDir: string;
    outDir: string;
    width: number;
    height: number;
}): Promise<{
    code: number;
    logs: string;
    updatedCredentialBundle?: { encrypted: string; keyId: string } | null;
}> {
    const { session, account, workspaceDir, homeDir, outDir, width, height } = params;
    let env: Record<string, string> = {
        CAROUSEL_WIDTH: String(width),
        CAROUSEL_HEIGHT: String(height),
        USE_CUTOUTS: session.useCutouts !== false ? '1' : '0',
        AGENT_PROVIDER: 'FALLBACK_RENDER',
    };
    let credMaterial: { env: Record<string, string>; captureUpdatedBundle: (h: string, b: any) => Promise<any> } | null = null;
    let origBundle: any = null;
    const aad = account ? { userId: String(session.userId), provider: String(account.provider) } : null;

    if (account && account.credentialBundleEnc && aad) {
        origBundle = decryptCredentialBundle(account.credentialBundleEnc, aad);
        const adapter = getAdapter(account.provider as AgentProviderId);
        credMaterial = await adapter.prepareCredentials(homeDir, origBundle, account.authMode);
        env = { ...env, ...credMaterial.env };
    }

    const uid = typeof process.getuid === 'function' ? process.getuid() : 1000;
    const gid = typeof process.getgid === 'function' ? process.getgid() : 1000;
    const containerName = `trimqa-car-${String(session.id).slice(0, 10)}-${Date.now().toString(36)}`;
    const dockerArgs: string[] = [
        'run',
        '--rm',
        '--user', `${uid}:${gid}`,
        '--name', containerName,
        '--label', `trimqa.carouselSessionId=${session.id}`,
        '--entrypoint', '/bin/bash',
        '--cpus', process.env.CAROUSEL_SANDBOX_CPUS || '2',
        '--memory', process.env.CAROUSEL_SANDBOX_MEMORY || '2500m',
        '--shm-size=1g',
        '--pids-limit', '1024',
        '--read-only',
        '--cap-drop=ALL',
        '--tmpfs', '/tmp:rw,noexec,nosuid,size=1024m',
        '--security-opt', 'no-new-privileges',
        '-v', `${workspaceDir}:/workspace`,
        '-v', `${homeDir}:/home/renderuser`,
        '-e', `SESSION_ID=${session.id}`,
    ];
    for (const [k, v] of Object.entries(env)) {
        dockerArgs.push('-e', `${k}=${v}`);
    }
    dockerArgs.push(SANDBOX_IMAGE, '/workspace/run-carousel.sh');

    const res = await runDockerContainer(dockerArgs, CAROUSEL_TIMEOUT_MS, containerName, outDir);

    let updatedCredentialBundle: { encrypted: string; keyId: string } | null = null;
    if (credMaterial && origBundle && aad) {
        const refreshed = await credMaterial.captureUpdatedBundle(homeDir, origBundle).catch(() => null);
        if (refreshed) {
            updatedCredentialBundle = encryptCredentialBundle(refreshed, aad);
        }
    }

    return { ...res, updatedCredentialBundle };
}

export async function processCarouselSession(prisma: any, session: any): Promise<void> {
    activeCarouselJobs++;
    const baseDir = await fs.promises.mkdtemp(path.join(os.tmpdir(), `trimqa-carousel-${session.id}-`));
    const workspaceDir = path.join(baseDir, 'workspace');
    const assetsDir = path.join(workspaceDir, 'assets');
    const carouselDir = path.join(workspaceDir, 'carousel');
    const outDir = path.join(workspaceDir, 'out');
    const homeDir = path.join(baseDir, 'home');

    try {
        await fs.promises.mkdir(assetsDir, { recursive: true, mode: 0o755 });
        await fs.promises.mkdir(carouselDir, { recursive: true, mode: 0o755 });
        await fs.promises.mkdir(outDir, { recursive: true, mode: 0o755 });
        await fs.promises.mkdir(homeDir, { recursive: true, mode: 0o755 });

        const scopedProjectId = String(session.projectId || '').trim();
        const isSquare = session.format === 'square';
        const width = 1080;
        const height = isSquare ? 1080 : 1350;
        const slideCount = Math.max(2, Math.min(12, Number(session.slideCount || 6)));

        const [project, brandProfile, socialAcc, projectAccounts, memoryRows, templateRow] = await Promise.all([
            prisma.project?.findFirst?.({ where: { id: scopedProjectId, userId: session.userId }, select: { name: true, description: true } }).catch(() => null),
            prisma.brandVoiceProfile?.findFirst?.({ where: { projectId: scopedProjectId, userId: session.userId } }).catch(() => null),
            prisma.socialAccount?.findFirst?.({ where: { projectId: scopedProjectId, userId: session.userId, isActive: true }, select: { username: true } }).catch(() => null),
            prisma.userVideoAgentAccount?.findMany?.({ where: { userId: session.userId, projectId: scopedProjectId } }).catch(() => []),
            prisma.agentMemory?.findMany?.({ where: { userId: session.userId, projectId: scopedProjectId, scope: { in: ['creative', 'all'] } }, orderBy: { updatedAt: 'desc' }, take: 20 }).catch(() => []),
            session.templateId
                ? prisma.carouselTemplate?.findFirst?.({
                      where: {
                          id: String(session.templateId),
                          OR: [{ isSystem: true }, { userId: session.userId, projectId: scopedProjectId }],
                      },
                  }).catch(() => null)
                : Promise.resolve(null),
        ]);

        await safeUpdateSession(prisma, session.id, {
            status: 'sourcing_assets',
            progressPercent: 18,
            progressMessage: 'Sourcing stock imagery & project context...',
        });

        const refUrls = Array.isArray(session.referenceAssetUrlsJson) ? session.referenceAssetUrlsJson : [];
        const { stockAssets, referenceAssets } = await fetchHostStockAssets({
            query: String(session.topicOrPrompt || 'minimalist social creator'),
            count: session.useStockPhotos === false ? 0 : Math.min(slideCount, 6),
            orientation: isSquare ? 'square' : 'portrait',
            assetsDir,
            referenceUrls: refUrls,
        });

        await fs.promises.writeFile(
            path.join(assetsDir, 'manifest.json'),
            JSON.stringify({ stockAssets, referenceAssets }, null, 2),
            'utf8'
        );

        const brandColors = Array.isArray(brandProfile?.colors) ? brandProfile.colors : [];
        const archetypeKey = templateRow?.archetypeKey || 'editorial_bold';
        const fallbackDeck = buildDeterministicFallbackDeck({
            topicOrPrompt: String(session.topicOrPrompt || ''),
            archetypeKey,
            slideCount: session.kind === 'build_template' ? 6 : slideCount,
            format: isSquare ? 'square' : 'portrait',
            brandName: String(project?.name || 'Trimqa'),
            handle: socialAcc?.username ? `@${String(socialAcc.username).replace(/^@/, '')}` : `@${String(project?.name || 'creator').toLowerCase().replace(/\s+/g, '')}`,
            accentColor: String(brandColors[0] || '#311B92'),
            secondaryColor: String(brandColors[1] || '#B8EB48'),
            stockAssets,
            usePanoramic: Boolean(session.usePanoramic),
        });

        await fs.promises.writeFile(
            path.join(carouselDir, 'fallback-slides-html.json'),
            JSON.stringify(fallbackDeck, null, 2),
            'utf8'
        );

        await fs.promises.writeFile(
            path.join(workspaceDir, 'CAROUSEL_REQUEST.json'),
            JSON.stringify(
                {
                    kind: session.kind,
                    mode: session.mode,
                    topicOrPrompt: session.topicOrPrompt,
                    format: session.format,
                    width,
                    height,
                    slideCount: session.kind === 'build_template' ? 6 : slideCount,
                    useStockPhotos: session.useStockPhotos !== false,
                    useCutouts: session.useCutouts !== false,
                    usePanoramic: Boolean(session.usePanoramic),
                    template: templateRow
                        ? {
                              id: templateRow.id,
                              name: templateRow.name,
                              category: templateRow.category,
                              archetypeKey: templateRow.archetypeKey,
                              designTokensJson: templateRow.designTokensJson,
                              htmlTemplate: templateRow.htmlTemplate,
                              cssTemplate: templateRow.cssTemplate,
                          }
                        : null,
                    brand: {
                        name: project?.name || 'Creator',
                        handle: socialAcc?.username || '',
                        tone: brandProfile?.tone || 'clear, confident, crisp',
                        audience: brandProfile?.targetAudience || '',
                        colors: brandColors,
                    },
                    creativeMemory: (memoryRows || []).map((m: any) => String(m.text || '')).filter(Boolean).slice(0, 10),
                    existingSlides: Array.isArray(session.slidesSpecJson) ? session.slidesSpecJson : [],
                },
                null,
                2
            ),
            'utf8'
        );

        await fs.promises.writeFile(path.join(workspaceDir, 'run-carousel.sh'), buildCarouselShellScript(), { mode: 0o755 });

        const excludedIds = new Set<string>();
        const failoverHistory: Array<Record<string, any>> = Array.isArray(session.failoverHistoryJson)
            ? [...session.failoverHistoryJson]
            : [];

        const orderedAccounts = [...(projectAccounts || [])];
        if (session.agentAccountId) {
            orderedAccounts.sort((a, b) => (a.id === session.agentAccountId ? -1 : b.id === session.agentAccountId ? 1 : 0));
        }

        let usedProvider = String(session.provider || 'ANTIGRAVITY');
        let usedFallbackRenderer = false;
        let containerSuccess = false;

        let candidate = pickCarouselAccount(orderedAccounts, excludedIds);
        while (candidate) {
            await safeUpdateSession(prisma, session.id, {
                status: 'building',
                provider: candidate.provider,
                agentAccountId: candidate.id,
                progressPercent: 42,
                progressMessage: `Designing & coding slides with ${getProviderDisplayName(candidate.provider)}...`,
            });

            const res = await runContainerCarouselPass({
                session,
                account: candidate,
                workspaceDir,
                homeDir,
                outDir,
                width,
                height,
            });

            if (res.updatedCredentialBundle) {
                await prisma.userVideoAgentAccount
                    ?.update?.({
                        where: { id: candidate.id },
                        data: {
                            credentialBundleEnc: res.updatedCredentialBundle.encrypted,
                            credentialKeyId: res.updatedCredentialBundle.keyId,
                            lastUsedAt: new Date(),
                        },
                    })
                    .catch(() => {});
            }

            if (res.code === 0 && fs.existsSync(path.join(outDir, 'slide-01.png'))) {
                usedProvider = String(candidate.provider);
                containerSuccess = true;
                break;
            }

            excludedIds.add(String(candidate.id));
            const quota = parseWorkerQuotaError(res.logs);
            failoverHistory.push({
                provider: candidate.provider,
                reason: quota.isQuotaError ? 'quota_exhausted' : `exit_${res.code}`,
                at: new Date().toISOString(),
            });

            if (quota.isQuotaError) {
                const quotaMsg = `${getProviderDisplayName(candidate.provider)} credits exhausted.`;
                await prisma.userVideoAgentAccount
                    ?.update?.({
                        where: { id: candidate.id },
                        data: {
                            quotaExhaustedAt: new Date(),
                            quotaResetAt: quota.resetAt ?? null,
                            lastQuotaMessage: quotaMsg,
                            lastError: quotaMsg,
                        },
                    })
                    .catch(() => {});
            }

            candidate = pickCarouselAccount(orderedAccounts, excludedIds);
        }

        // Seamless deterministic fallback inside Playwright container if user has zero CLI accounts or all failed
        if (!containerSuccess) {
            usedFallbackRenderer = true;
            await safeUpdateSession(prisma, session.id, {
                status: 'rendering_slides',
                progressPercent: 62,
                progressMessage: 'Rendering flagship archetype slides in Chromium...',
                failoverHistoryJson: failoverHistory,
            });
            const fallbackRes = await runContainerCarouselPass({
                session,
                account: null,
                workspaceDir,
                homeDir,
                outDir,
                width,
                height,
            });
            if (fallbackRes.code !== 0 || !fs.existsSync(path.join(outDir, 'slide-01.png'))) {
                throw new Error(`Carousel Chromium render failed (code ${fallbackRes.code}): ${fallbackRes.logs.slice(0, 300)}`);
            }
        }

        await safeUpdateSession(prisma, session.id, {
            status: 'uploading',
            progressPercent: 85,
            progressMessage: 'Uploading high-DPI PNG slides & LinkedIn PDF...',
        });

        const qaReportPath = path.join(outDir, 'qa-report.json');
        const qaReport = fs.existsSync(qaReportPath)
            ? JSON.parse(await fs.promises.readFile(qaReportPath, 'utf8'))
            : { slideCount: 0, pdfGenerated: false, slides: [] };

        const htmlDeckPath = path.join(carouselDir, 'slides-html.json');
        const slidesSpec = fs.existsSync(htmlDeckPath)
            ? JSON.parse(await fs.promises.readFile(htmlDeckPath, 'utf8'))
            : fallbackDeck;

        const templateBundlePath = path.join(outDir, 'template-bundle.json');
        const templateBundle = fs.existsSync(templateBundlePath)
            ? JSON.parse(await fs.promises.readFile(templateBundlePath, 'utf8'))
            : null;

        const pngFiles = (await fs.promises.readdir(outDir))
            .filter((f) => /^slide-\d+\.png$/i.test(f))
            .sort();

        const keyPrefix =
            session.kind === 'build_template'
                ? `carousel-templates/${session.userId}/${scopedProjectId || 'default'}/${session.id}`
                : `carousels/${session.userId}/${scopedProjectId || 'default'}/${session.id}`;

        const slideUrls: string[] = [];
        for (const f of pngFiles) {
            const uploaded = await uploadArtifactToR2(path.join(outDir, f), `${keyPrefix}/${f}`, 'image/png');
            slideUrls.push(uploaded.url);
        }

        let pdfUrl: string | null = null;
        let pdfKey: string | null = null;
        const pdfPath = path.join(outDir, 'carousel.pdf');
        if (fs.existsSync(pdfPath)) {
            const up = await uploadArtifactToR2(pdfPath, `${keyPrefix}/carousel.pdf`, 'application/pdf');
            pdfUrl = up.url;
            pdfKey = up.key;
        }

        if (session.kind === 'build_template') {
            const createdTpl = await prisma.carouselTemplate?.create?.({
                data: {
                    userId: session.userId,
                    projectId: scopedProjectId,
                    name: String(templateBundle?.name || session.topicOrPrompt || 'Custom Template').slice(0, 64),
                    category: String(templateBundle?.category || 'Custom'),
                    archetypeKey: 'custom_html',
                    description: String(templateBundle?.description || session.topicOrPrompt || '').slice(0, 240),
                    aspectRatio: isSquare ? '1:1' : '4:5',
                    slideCountDefault: slideUrls.length || 6,
                    isSystem: false,
                    designTokensJson: templateBundle?.designTokensJson || {},
                    htmlTemplate: templateBundle?.htmlTemplate || null,
                    cssTemplate: templateBundle?.cssTemplate || slidesSpec?.globalCss || null,
                    referenceImageUrlsJson: refUrls,
                    sampleSlidesJson: Array.isArray(templateBundle?.sampleSlides)
                        ? templateBundle.sampleSlides
                        : slidesSpec?.slides || [],
                    previewSlideUrlsJson: slideUrls,
                    generatedByProvider: usedFallbackRenderer ? 'TRIMQA_ENGINE' : usedProvider,
                },
            });
            if (createdTpl?.id) {
                await safeUpdateSession(prisma, session.id, { templateId: createdTpl.id });
            }
        } else {
            if (session.templateId) {
                await prisma.carouselTemplate
                    ?.updateMany?.({
                        where: { id: String(session.templateId) },
                        data: { useCount: { increment: 1 } },
                    })
                    .catch(() => {});
            }

            if (session.postId) {
                const post = await prisma.socialPost?.findFirst?.({
                    where: { id: String(session.postId), userId: session.userId, projectId: scopedProjectId },
                });
                if (post) {
                    const prevMeta = (post.metadata && typeof post.metadata === 'object' ? post.metadata : {}) as Record<string, any>;
                    await prisma.socialPost.updateMany({
                        where: { id: post.id, userId: session.userId, projectId: scopedProjectId },
                        data: {
                            mediaUrls: slideUrls,
                            thumbnailUrl: slideUrls[0] || post.thumbnailUrl,
                            metadata: {
                                ...prevMeta,
                                carouselSessionId: session.id,
                                carouselPdfUrl: pdfUrl,
                                templateId: session.templateId || null,
                                archetypeKey,
                            },
                        },
                    });
                }
            }
        }

        // Persist Playwright QA / repair insights into self-learning AgentMemory (project-isolated)
        const repairedCount = Array.isArray(qaReport?.slides) ? qaReport.slides.filter((s: any) => s.repaired).length : 0;
        if (repairedCount > 0 && prisma.agentMemory?.create) {
            await prisma.agentMemory
                .create({
                    data: {
                        userId: session.userId,
                        projectId: scopedProjectId,
                        kind: 'preference',
                        scope: 'creative',
                        key: `carousel:qa_density:${archetypeKey}`,
                        text: `Keep carousel slides slightly shorter for ${archetypeKey} (Playwright tightened overflow on ${repairedCount} slide(s)).`,
                        payload: { archetypeKey, repairedCount, format: session.format },
                        weight: 1,
                    },
                })
                .catch(() => {});
        }

        await safeUpdateSession(prisma, session.id, {
            status: 'completed',
            progressPercent: 100,
            progressMessage: usedFallbackRenderer
                ? 'Carousel ready (rendered with Trimqa Flagship Engine)'
                : `Carousel ready (${getProviderDisplayName(usedProvider)})`,
            stockAssetsJson: stockAssets.map(({ localFile: _l, containerPath: _c, ...rest }) => rest),
            slidesSpecJson: Array.isArray(slidesSpec?.slides) ? slidesSpec.slides : [],
            slideUrlsJson: slideUrls,
            pdfUrl,
            pdfKey,
            qaReportJson: qaReport,
            failoverHistoryJson: failoverHistory,
            completedAt: new Date(),
            errorMessage: null,
        });
    } catch (err: any) {
        const msg = String(err?.message || 'Carousel generation failed.').slice(0, 600);
        await safeUpdateSession(prisma, session.id, {
            status: 'failed',
            progressMessage: 'Carousel failed',
            errorMessage: msg,
        });
    } finally {
        activeCarouselJobs = Math.max(0, activeCarouselJobs - 1);
        await fs.promises.rm(baseDir, { recursive: true, force: true }).catch(() => {});
    }
}

export function startCarouselWorker(prisma: any): NodeJS.Timeout {
    let ticking = false;
    const tick = async () => {
        if (ticking || activeCarouselJobs >= MAX_CONCURRENT_CAROUSELS) return;
        ticking = true;
        try {
            const staleCutoff = new Date(Date.now() - STALE_RUNNING_MS);
            await prisma.carouselRenderSession
                ?.updateMany?.({
                    where: {
                        status: { in: ['researching', 'sourcing_assets', 'building', 'rendering_slides', 'qa_checking', 'uploading'] },
                        updatedAt: { lt: staleCutoff },
                    },
                    data: {
                        status: 'failed',
                        progressMessage: 'Timed out',
                        errorMessage: 'Carousel generation timed out. Please retry.',
                    },
                })
                .catch(() => {});

            while (activeCarouselJobs < MAX_CONCURRENT_CAROUSELS) {
                const candidate = await prisma.carouselRenderSession
                    ?.findFirst?.({
                        where: { status: 'queued' },
                        orderBy: { createdAt: 'asc' },
                    })
                    .catch(() => null);
                if (!candidate) break;

                const claimed = await prisma.carouselRenderSession.updateMany({
                    where: { id: candidate.id, status: 'queued' },
                    data: {
                        status: 'researching',
                        progressPercent: 8,
                        progressMessage: 'Initializing isolated Carousel Swarm...',
                    },
                });
                if (Number(claimed?.count || 0) === 0) continue;

                void processCarouselSession(prisma, candidate);
            }
        } catch (err: any) {
            console.warn('[carousel-worker] poll error:', err?.message || err);
        } finally {
            ticking = false;
        }
    };

    return setInterval(() => void tick(), POLL_INTERVAL_MS);
}
