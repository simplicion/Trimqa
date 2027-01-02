import crypto from 'crypto';
import fs from 'fs';
import os from 'os';
import path from 'path';
import { spawn } from 'child_process';
import { findFlagshipTemplate } from '../../../packages/domains/social-media/src/creative/flagship-templates';
import { AgentProviderId, getProviderDisplayName, providerPriorityRank } from './adapters/types';
import { parseWorkerQuotaError } from './quota-parser';
import { downloadArtifactFromR2, uploadArtifactToR2 } from './r2-uploader';
import {
    SANDBOX_IMAGE,
    ensurePersistentCapsuleCacheDir,
    getAdapter,
    pruneCapsuleCacheLru,
    resolveDefaultCapsuleCacheDir,
    runDockerContainer,
} from './sandbox-runner';
import { hasHostContainerHeadroom, setFastLaneDemand } from './host-container-semaphore';
import { decryptCredentialBundle, encryptCredentialBundle } from './vault';
// eslint-disable-next-line @typescript-eslint/no-var-requires
const { buildCarouselDirectorPlan, buildCarouselAgentPrompt } = require('../sandbox/carousel-director.mjs');
// eslint-disable-next-line @typescript-eslint/no-var-requires
const { buildCompiledCarouselDeck } = require('../sandbox/carousel-runtime.mjs');

const POLL_INTERVAL_MS = Math.max(1000, Number(process.env.CAROUSEL_POLL_INTERVAL_MS || 2500));
const CAROUSEL_TIMEOUT_MS = Math.max(60_000, Number(process.env.CAROUSEL_SANDBOX_TIMEOUT_MS || 6 * 60 * 1000));
const STALE_RUNNING_MS = 8 * 60 * 1000;
const MAX_CONCURRENT_CAROUSELS = Math.max(1, Number(process.env.MAX_CONCURRENT_CAROUSELS || 2));

let activeCarouselJobs = 0;
const activeCarouselSessionIds = new Set<string>();
let wakeCarouselTickFn: (() => void) | null = null;

export function triggerCarouselWorkerTick(): void {
    wakeCarouselTickFn?.();
}

export function resolveDefaultCarouselCapsuleCacheDir(): string {
    const base = ensurePersistentCapsuleCacheDir() || resolveDefaultCapsuleCacheDir();
    const carDir = path.join(base, 'carousel');
    try {
        fs.mkdirSync(carDir, { recursive: true, mode: 0o700 });
    } catch {
        // Fallback safely
    }
    return carDir;
}

export async function verifyTarGzSafe(
    filePath: string,
    expectedSha?: string,
): Promise<{ ok: boolean; actualSha: string; entries: string[]; reason?: string }> {
    try {
        const st = await fs.promises.stat(filePath);
        if (!st.isFile() || st.size <= 32) {
            return { ok: false, actualSha: '', entries: [], reason: 'empty_or_missing' };
        }
        const buf = await fs.promises.readFile(filePath);
        const actualSha = crypto.createHash('sha256').update(buf).digest('hex');
        if (expectedSha && expectedSha !== 'latest' && actualSha !== expectedSha) {
            return { ok: false, actualSha, entries: [], reason: 'sha256_mismatch' };
        }
        const listed = await new Promise<{ code: number; stdout: string }>((resolve) => {
            const t = spawn('tar', ['-tzf', filePath], { stdio: ['ignore', 'pipe', 'ignore'] });
            let stdout = '';
            t.stdout?.on('data', (chunk) => {
                stdout += chunk.toString('utf8');
            });
            t.on('close', (c) => resolve({ code: typeof c === 'number' ? c : 1, stdout }));
            t.on('error', () => resolve({ code: 1, stdout: '' }));
        });
        if (listed.code !== 0) {
            return { ok: false, actualSha, entries: [], reason: 'corrupt_tar' };
        }
        // Inspect verbose tar listing to reject symlinks, hardlinks, FIFOs, and block/char device nodes
        const verboseListed = await new Promise<{ code: number; stdout: string }>((resolve) => {
            const tv = spawn('tar', ['-tvzf', filePath], { stdio: ['ignore', 'pipe', 'ignore'] });
            let stdout = '';
            tv.stdout?.on('data', (chunk) => {
                stdout += chunk.toString('utf8');
            });
            tv.on('close', (c) => resolve({ code: typeof c === 'number' ? c : 1, stdout }));
            tv.on('error', () => resolve({ code: 1, stdout: '' }));
        });
        if (verboseListed.code !== 0) {
            return { ok: false, actualSha, entries: [], reason: 'corrupt_tar_verbose' };
        }
        const verboseLines = verboseListed.stdout
            .split(/\r?\n/)
            .map((l) => l.trim())
            .filter(Boolean);
        for (const line of verboseLines) {
            const firstChar = line.charAt(0);
            if (['l', 'b', 'c', 'p', 'h'].includes(firstChar) || line.includes(' -> ')) {
                return { ok: false, actualSha, entries: [], reason: `unsafe_tar_entry_type:${line.slice(0, 80)}` };
            }
        }
        const entries = listed.stdout
            .split(/\r?\n/)
            .map((e) => e.trim())
            .filter(Boolean);
        if (entries.length === 0) {
            return { ok: false, actualSha, entries: [], reason: 'empty_archive' };
        }
        for (const entry of entries) {
            if (
                entry.startsWith('/') ||
                entry.includes('\\') ||
                entry.split('/').some((seg) => seg === '..')
            ) {
                return { ok: false, actualSha, entries, reason: `unsafe_path:${entry}` };
            }
        }
        return { ok: true, actualSha, entries };
    } catch {
        return { ok: false, actualSha: '', entries: [], reason: 'verify_error' };
    }
}

export function buildExpectedCarouselCapsuleR2Key(
    userId: string,
    projectId: string | null | undefined,
    templateId: string,
): string {
    const safeUser = String(userId || '').trim();
    const scopedPid = String(projectId || '_root').trim().replace(/[^a-zA-Z0-9._-]/g, '_') || '_root';
    const safeTpl = String(templateId || 'tpl').trim().replace(/[^a-zA-Z0-9._-]/g, '_') || 'tpl';
    return `carousel/capsules/${safeUser}/${scopedPid}/${safeTpl}/capsule.tar.gz`;
}

export function buildPatchedRegenerateSlides(params: {
    existingSlides: any[];
    fallbackSlides?: any[];
    regenerateIndex: number;
    instruction?: string;
}): any[] {
    const existing = Array.isArray(params.existingSlides) ? params.existingSlides : [];
    const fallback = Array.isArray(params.fallbackSlides) ? params.fallbackSlides : [];
    const idx = Math.max(0, Math.min(existing.length - 1, Number(params.regenerateIndex) || 0));
    const instruction = String(params.instruction || '').trim();

    return existing.map((slide, i) => {
        if (i !== idx) return slide;
        const clone = slide && typeof slide === 'object' ? { ...slide } : {};
        const fbCandidate = fallback[idx] || fallback[0];
        if (typeof clone.html === 'string' && clone.html.trim().length > 0) {
            if (fbCandidate && typeof fbCandidate.html === 'string' && fbCandidate.html.trim().length > 0) {
                clone.html = fbCandidate.html;
            } else if (instruction) {
                clone.html = clone.html.replace(/<h[12]([^>]*)>[\s\S]*?<\/h[12]>/i, `<h1$1>${instruction.slice(0, 90)}</h1>`);
            }
            clone.regeneratedInstruction = instruction || clone.regeneratedInstruction;
            return clone;
        }
        const fbHeadline = fbCandidate?.headline || fbCandidate?.title;
        const fbBody = fbCandidate?.body || fbCandidate?.subtitle;
        return {
            ...clone,
            ...(fbHeadline ? { headline: fbHeadline, title: fbHeadline } : {}),
            ...(fbBody ? { body: fbBody } : {}),
            ...(instruction ? { headline: instruction.slice(0, 90), title: instruction.slice(0, 90) } : {}),
            regeneratedAt: new Date().toISOString(),
        };
    });
}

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

export interface CarouselSlidePlan {
    index: number;
    role: 'hook' | 'reveal' | 'contrast' | 'steps' | 'deep_dive' | 'cta';
    headline: string;
    highlightPhrase: string;
    body: string;
    bullets: string[];
    imageQuery: string;
    needsCutout: boolean;
    cropFocus: 'upper_third' | 'center' | 'top' | 'bottom';
    iconName: 'sparkles' | 'target' | 'layers' | 'chart' | 'check' | 'arrow';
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

function stripPromptFiller(prompt: string): string {
    return String(prompt || '')
        .replace(/^(create|make|build|design|generate|write)\s+(a|an|me\s+a)?\s*(carousel|post|deck|slides?)\s+(about|on|for)\s+/i, '')
        .replace(/^REGENERATE SLIDE INDEX \d+:\s*/i, '')
        .trim();
}

function extractTopicKeywords(topic: string): string[] {
    const stop = new Set([
        'about', 'with', 'that', 'this', 'from', 'your', 'into', 'how', 'why', 'what',
        'when', 'for', 'and', 'the', 'you', 'are', 'our', 'more', 'most', 'best',
    ]);
    return stripPromptFiller(topic)
        .toLowerCase()
        .replace(/[^a-z0-9\s]/g, ' ')
        .split(/\s+/)
        .filter((w) => w.length >= 3 && !stop.has(w))
        .slice(0, 6);
}

/**
 * Pass 1: Deterministic Art-Direction & Research Plan per slide.
 * Extracts distinct search queries, cutout hints, icon hints, and creative editorial bullets
 * so neither short prompts nor multi-slide decks look repetitive.
 */
export function buildCarouselResearchPlan(params: {
    topicOrPrompt: string;
    slideCount: number;
    useCutouts: boolean;
    hasReferences: boolean;
    brandAudience?: string;
    brandTone?: string;
}): {
    coreTopic: string;
    keywords: string[];
    queries: string[];
    slides: CarouselSlidePlan[];
} {
    const count = Math.max(2, Math.min(12, Number(params.slideCount || 6)));
    const rawCore = stripPromptFiller(params.topicOrPrompt) || 'Modern Brand Growth Strategy';
    const coreTopic = rawCore.split(/[.!?\n]/)[0].trim().slice(0, 72) || rawCore.slice(0, 72);
    const words = coreTopic.split(/\s+/).filter(Boolean);
    const keywords = extractTopicKeywords(rawCore);
    const subjectTerm = keywords.slice(0, 3).join(' ') || 'confident founder studio';

    const queryTemplates = [
        `${subjectTerm} portrait studio lighting`,
        `${subjectTerm} flat lay workspace minimal`,
        `${subjectTerm} strategist working laptop`,
        `${subjectTerm} notebook planning sketch`,
        `${subjectTerm} presentation analytics chart`,
        `${subjectTerm} smiling founder portrait`,
    ];

    const iconCycle: CarouselSlidePlan['iconName'][] = ['sparkles', 'target', 'layers', 'chart', 'check', 'arrow'];
    const roles: CarouselSlidePlan['role'][] = ['hook', 'reveal', 'contrast', 'steps', 'deep_dive', 'cta'];

    const slides: CarouselSlidePlan[] = [];
    for (let i = 0; i < count; i++) {
        const isFirst = i === 0;
        const isLast = i === count - 1;
        const role: CarouselSlidePlan['role'] = isFirst ? 'hook' : isLast ? 'cta' : roles[((i - 1) % 4) + 1];
        const query = queryTemplates[i % queryTemplates.length];

        let headline = coreTopic;
        let highlightPhrase = words.slice(-2).join(' ');
        let body = '';
        let bullets: string[] = [];

        if (isFirst) {
            headline = words.length <= 9 ? coreTopic : `${words.slice(0, 8).join(' ')}`;
            highlightPhrase = words.length >= 3 ? words.slice(-2).join(' ') : coreTopic;
            body = params.hasReferences
                ? 'A visual breakdown tailored to your brief — clear hierarchy, sharp proof, zero noise.'
                : 'Swipe through the key shifts that separate memorable brands from forgettable posts.';
            bullets = [];
        } else if (isLast) {
            const shortNoun = words.slice(0, 4).join(' ');
            headline = `Ready to Elevate ${shortNoun}?`;
            highlightPhrase = shortNoun;
            body = 'Save this checklist before your next sprint and apply one clear move today.';
            bullets = ['Bookmark for next campaign', 'Share with your creative team'];
        } else if (role === 'reveal') {
            const nounTopic = keywords.slice(0, 3).map((k) => k[0].toUpperCase() + k.slice(1)).join(' ') || 'Positioning';
            headline = `Why ${nounTopic} Matters`;
            highlightPhrase = 'Matters';
            body = params.brandAudience
                ? `Built directly around what moves ${params.brandAudience} from scrolling to trusting.`
                : 'Strong positioning removes guesswork and turns casual readers into repeat buyers.';
            bullets = [
                'Clear differentiation in 3 seconds',
                'Proof backed by real workflows',
                'Consistent look across every slide',
                'Saves build compounding reach',
            ];
        } else if (role === 'contrast') {
            headline = 'What Happens When You Skip Focus?';
            highlightPhrase = 'Skip Focus';
            body = 'Generic templates blend into the feed. Specific systems trigger saves, shares, and replies.';
            bullets = [
                'Mixed visual hierarchy',
                'Cluttered copy walls',
                'No clear next action',
                'Zero memorable anchor',
            ];
        } else if (role === 'steps') {
            const nounTopic = keywords.slice(0, 3).map((k) => k[0].toUpperCase() + k.slice(1)).join(' ') || 'This System';
            headline = `How to Apply ${nounTopic}`;
            highlightPhrase = nounTopic;
            body = 'Follow this 4-step sequence cleanly from hook to final call to action.';
            bullets = [
                'Lead with one sharp tension point',
                'Show proof through visual contrast',
                'Cut every slide below 35 words',
                'Close with a single bookmark cue',
            ];
        } else {
            headline = `How Structure Amplifies Impact`;
            highlightPhrase = 'Amplifies Impact';
            body = params.brandTone
                ? `Engineered with a ${params.brandTone} voice that feels human, direct, and actionable.`
                : 'Every element serves one job: make the insight scannable in under five seconds.';
            bullets = [
                'Focal portrait or clean product frame',
                'Scannable micro-pills over paragraphs',
                'High contrast typography across feeds',
            ];
        }

        slides.push({
            index: i,
            role,
            headline,
            highlightPhrase,
            body,
            bullets,
            imageQuery: query,
            needsCutout: params.useCutouts && (i === 0 || i === 2 || i === 3 || isLast),
            cropFocus: i === 0 || i === 2 || isLast ? 'upper_third' : 'center',
            iconName: iconCycle[i % iconCycle.length],
        });
    }

    return {
        coreTopic,
        keywords,
        queries: Array.from(new Set(queryTemplates)),
        slides,
    };
}

/**
 * Pass 2: Fetches deduplicated commercial-safe stock photos across MULTIPLE per-slide queries
 * (Pexels, Pixabay, Openverse) + optional user Project Library images on the worker host.
 * Reference screenshots (up to 5) are mirrored to both /workspace/assets and /workspace/references.
 */
export async function fetchHostStockAssets(params: {
    query: string;
    queries?: string[];
    count: number;
    orientation: 'portrait' | 'square';
    assetsDir: string;
    referencesDir?: string;
    referenceUrls?: string[];
    libraryImages?: Array<{ id: string; title?: string; url: string }>;
    avoidIds?: Set<string>;
}): Promise<{ stockAssets: HostStockAsset[]; referenceAssets: HostStockAsset[] }> {
    const {
        query,
        queries = [],
        count,
        orientation,
        assetsDir,
        referencesDir,
        referenceUrls = [],
        libraryImages = [],
    } = params;
    const usedIds = params.avoidIds || new Set<string>();
    const stockAssets: HostStockAsset[] = [];
    const referenceAssets: HostStockAsset[] = [];

    await fs.promises.mkdir(assetsDir, { recursive: true });
    if (referencesDir) {
        await fs.promises.mkdir(referencesDir, { recursive: true });
    }

    // 1. Download user reference / library screenshots in parallel (up to 5)
    const cleanRefUrls = referenceUrls
        .slice(0, 5)
        .map((u, i) => ({ refUrl: String(u || '').trim(), idx: i + 1 }))
        .filter((x) => Boolean(x.refUrl));
    const refResults = await Promise.all(
        cleanRefUrls.map(async ({ refUrl, idx }) => {
            const fileName = `ref-${String(idx).padStart(2, '0')}.png`;
            const localFile = path.join(assetsDir, fileName);
            if (!(await safeDownloadToFile(refUrl, localFile))) return null;
            if (referencesDir) {
                await fs.promises.copyFile(localFile, path.join(referencesDir, fileName)).catch(() => {});
            }
            return {
                sourceId: `ref:${idx}`,
                provider: 'reference' as const,
                title: `Reference Asset ${idx}`,
                url: refUrl,
                attribution: 'Creator Reference',
                license: 'User Asset',
                localFile,
                containerPath: `/workspace/assets/${fileName}`,
            };
        }),
    );
    for (const r of refResults) {
        if (r) referenceAssets.push(r);
    }

    if (count <= 0) return { stockAssets, referenceAssets };

    const candidates: Array<Omit<HostStockAsset, 'localFile' | 'containerPath'>> = [];

    // 2. Include relevant Project Library images (up to 2) so brand photos/people blend seamlessly
    for (const lib of libraryImages.slice(0, 2)) {
        const sourceId = `library:${lib.id}`;
        if (!lib.url || usedIds.has(sourceId)) continue;
        candidates.push({
            sourceId,
            provider: 'library',
            title: String(lib.title || 'Project Library Image').slice(0, 120),
            url: lib.url,
            attribution: 'Project Library',
            license: 'Owned Asset',
            width: 1080,
            height: 1350,
        });
    }

    const searchQueries = (queries.length > 0 ? queries : [query])
        .map((q) => String(q || '').trim().slice(0, 100))
        .filter(Boolean)
        .slice(0, 4);
    if (searchQueries.length === 0) searchQueries.push('modern business workspace creator');

    const pexelsKey = (process.env.PEXELS_API_KEY || '').trim();
    const pixabayKey = (process.env.PIXABAY_API_KEY || process.env.NEXT_PUBLIC_PIXABAY_API_KEY || '').trim();
    const perQuery = Math.max(3, Math.ceil((count * 2) / searchQueries.length));

    // Execute search queries concurrently across Pexels -> Pixabay -> Openverse
    const perQueryCandidates = await Promise.all(
        searchQueries.map(async (rawQ) => {
            const local: Array<Omit<HostStockAsset, 'localFile' | 'containerPath'>> = [];
            const q = encodeURIComponent(rawQ);
            if (pexelsKey) {
                try {
                    const pexRes = await fetch(
                        `https://api.pexels.com/v1/search?query=${q}&per_page=${Math.min(10, perQuery)}&orientation=${orientation}`,
                        { headers: { Authorization: pexelsKey }, signal: AbortSignal.timeout(10_000) }
                    );
                    if (pexRes.ok) {
                        const json: any = await pexRes.json();
                        for (const photo of json?.photos || []) {
                            const srcUrl = photo?.src?.large2x || photo?.src?.large || photo?.src?.original;
                            if (!srcUrl) continue;
                            local.push({
                                sourceId: `pexels:${photo.id}`,
                                provider: 'pexels',
                                title: String(photo.alt || rawQ).slice(0, 120),
                                url: srcUrl,
                                attribution: `Photo by ${photo.photographer || 'Pexels Contributor'} on Pexels`,
                                license: 'Pexels License',
                                width: Number(photo.width || 1080),
                                height: Number(photo.height || 1350),
                            });
                        }
                    }
                } catch {
                    // Fall through
                }
            }
            if (local.length < perQuery && pixabayKey) {
                try {
                    const pixRes = await fetch(
                        `https://pixabay.com/api/?key=${encodeURIComponent(pixabayKey)}&q=${q}&image_type=photo&safesearch=true&per_page=${Math.min(10, perQuery)}`,
                        { signal: AbortSignal.timeout(10_000) }
                    );
                    if (pixRes.ok) {
                        const json: any = await pixRes.json();
                        for (const hit of json?.hits || []) {
                            const srcUrl = hit.largeImageURL || hit.webformatURL;
                            if (!srcUrl) continue;
                            local.push({
                                sourceId: `pixabay:${hit.id}`,
                                provider: 'pixabay',
                                title: String(hit.tags || rawQ).slice(0, 120),
                                url: srcUrl,
                                attribution: `Photo by ${hit.user || 'Pixabay Contributor'} on Pixabay`,
                                license: 'Pixabay Content License',
                                width: Number(hit.imageWidth || 1080),
                                height: Number(hit.imageHeight || 1350),
                            });
                        }
                    }
                } catch {
                    // Fall through
                }
            }
            if (local.length === 0) {
                try {
                    const ovRes = await fetch(
                        `https://api.openverse.org/v1/images/?q=${q}&license_type=commercial&page_size=${Math.min(8, perQuery)}`,
                        {
                            headers: { 'User-Agent': 'TrimqaCarouselEngine/2.0' },
                            signal: AbortSignal.timeout(10_000),
                        }
                    );
                    if (ovRes.ok) {
                        const json: any = await ovRes.json();
                        for (const item of json?.results || []) {
                            if (!item.url) continue;
                            local.push({
                                sourceId: `openverse:${item.id}`,
                                provider: 'openverse',
                                title: String(item.title || rawQ).slice(0, 120),
                                url: item.url,
                                attribution: `${item.creator || 'Openverse Creator'} (${String(item.license || 'CC-BY').toUpperCase()})`,
                                license: String(item.license || 'CC-BY').toUpperCase(),
                                width: Number(item.width || 1080),
                                height: Number(item.height || 1350),
                            });
                        }
                    }
                } catch {
                    // Continue
                }
            }
            return local;
        }),
    );
    for (const group of perQueryCandidates) {
        for (const item of group) {
            if (usedIds.has(item.sourceId) || candidates.some((c) => c.sourceId === item.sourceId)) continue;
            candidates.push(item);
        }
    }

    // Parallel host asset download with pool concurrency = 4
    const poolSize = 4;
    const pickedCandidates: Array<{ c: Omit<HostStockAsset, 'localFile' | 'containerPath'>; idx: number }> = [];
    for (const c of candidates) {
        if (pickedCandidates.length >= count) break;
        if (usedIds.has(c.sourceId)) continue;
        usedIds.add(c.sourceId);
        pickedCandidates.push({ c, idx: pickedCandidates.length + 1 });
    }
    const downloadedByIdx = new Map<number, HostStockAsset>();
    for (let start = 0; start < pickedCandidates.length; start += poolSize) {
        const chunk = pickedCandidates.slice(start, start + poolSize);
        await Promise.all(
            chunk.map(async ({ c, idx }) => {
                const fileName = `stock-${String(idx).padStart(2, '0')}.jpg`;
                const localFile = path.join(assetsDir, fileName);
                if (await safeDownloadToFile(c.url, localFile)) {
                    downloadedByIdx.set(idx, {
                        ...c,
                        localFile,
                        containerPath: `/workspace/assets/${fileName}`,
                    });
                }
            })
        );
    }
    for (const { idx } of pickedCandidates) {
        const item = downloadedByIdx.get(idx);
        if (item) stockAssets.push(item);
    }

    return { stockAssets, referenceAssets };
}

function renderInlineSvgIcon(name: CarouselSlidePlan['iconName'], color: string, size = 28): string {
    const common = `width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="${color}" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"`;
    switch (name) {
        case 'sparkles':
            return `<svg ${common}><path d="M12 3l1.9 5.1L19 10l-5.1 1.9L12 17l-1.9-5.1L5 10l5.1-1.9L12 3z"/><path d="M19 3v4M21 5h-4"/></svg>`;
        case 'target':
            return `<svg ${common}><circle cx="12" cy="12" r="9"/><circle cx="12" cy="12" r="5"/><circle cx="12" cy="12" r="1.5"/></svg>`;
        case 'layers':
            return `<svg ${common}><polygon points="12 2 2 7 12 12 22 7 12 2"/><polyline points="2 17 12 22 22 17"/><polyline points="2 12 12 17 22 12"/></svg>`;
        case 'chart':
            return `<svg ${common}><path d="M3 3v18h18"/><rect x="7" y="10" width="3" height="7" rx="1"/><rect x="12" y="6" width="3" height="11" rx="1"/><rect x="17" y="13" width="3" height="4" rx="1"/></svg>`;
        case 'check':
            return `<svg ${common}><polyline points="20 6 9 17 4 12"/></svg>`;
        case 'arrow':
        default:
            return `<svg ${common}><line x1="5" y1="12" x2="19" y2="12"/><polyline points="12 5 19 12 12 19"/></svg>`;
    }
}

function highlightHeadlineHtml(headline: string, phrase: string, hlClass: string): string {
    const safeHead = escapeHtml(headline);
    const safePhrase = escapeHtml(phrase);
    if (!safePhrase || !safeHead.toLowerCase().includes(safePhrase.toLowerCase())) {
        return safeHead;
    }
    const idx = safeHead.toLowerCase().indexOf(safePhrase.toLowerCase());
    const before = safeHead.slice(0, idx);
    const match = safeHead.slice(idx, idx + safePhrase.length);
    const after = safeHead.slice(idx + safePhrase.length);
    return `${before}<span class="${hlClass}">${match}</span>${after}`;
}

/**
 * Screenshot-faithful deterministic HTML/CSS slide compiler for flagship archetypes
 * (`business_colorblock_cutout` matching Market Value screenshot, `scrapbook_collage_panoramic`
 * matching Journal Scrapbook screenshot, and high-craft typographic editorial archetypes).
 * Varies geometry cleanly across every slide with zero fake placeholder text.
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
    planSlides?: CarouselSlidePlan[];
    templateTokens?: any;
    customHtmlTemplate?: string | null;
    customCssTemplate?: string | null;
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
    const brand = escapeHtml(params.brandName || 'Trimqa');
    const handle = escapeHtml(params.handle || '@trimqa');
    const plan =
        params.planSlides && params.planSlides.length === count
            ? params.planSlides
            : buildCarouselResearchPlan({
                  topicOrPrompt: params.topicOrPrompt,
                  slideCount: count,
                  useCutouts: true,
                  hasReferences: false,
              }).slides;

    // Route 7 compiled flagship archetypes & custom_html slot templates through @trimqa/carousel-runtime
    const compiled = buildCompiledCarouselDeck({
        archetypeKey: params.archetypeKey,
        slideCount: count,
        format: params.format,
        brandName: params.brandName,
        handle: params.handle,
        tokens: params.templateTokens || {},
        accentColor: accent,
        secondaryColor: lime,
        stockAssets: params.stockAssets,
        usePanoramic: params.usePanoramic,
        planSlides: plan,
        customHtmlTemplate: params.customHtmlTemplate || null,
        customCssTemplate: params.customCssTemplate || null,
    });
    if (compiled) {
        return compiled;
    }

    const isScrapbook = params.archetypeKey === 'scrapbook_collage_panoramic';
    const isColorBlock = params.archetypeKey === 'business_colorblock_cutout';

    const globalCss = isScrapbook
        ? `
          .slide-root { background: #1e2d38; padding: 52px; font-family: 'Plus Jakarta Sans', 'Inter', sans-serif; color: #111827; display:flex; align-items:center; justify-content:center; }
          .sheet { width: 100%; height: 100%; background-color: #fbfaf6; background-image: linear-gradient(to right, rgba(148,163,184,.24) 1px, transparent 1px), linear-gradient(to bottom, rgba(148,163,184,.24) 1px, transparent 1px); background-size: 38px 38px; border-radius: 16px; padding: 66px; position: relative; box-shadow: 0 28px 64px rgba(0,0,0,0.34); display:flex; flex-direction:column; justify-content:space-between; }
          .clip { position:absolute; top:-22px; left:50%; transform:translateX(-50%); width:130px; height:44px; background:#334155; border-radius:10px; border:4px solid #cbd5e1; box-shadow:0 8px 18px rgba(0,0,0,0.28); }
          .tape { position:absolute; top:-16px; right:64px; width:136px; height:42px; background:rgba(253,224,71,0.72); transform:rotate(6deg); box-shadow:0 4px 10px rgba(0,0,0,0.12); }
          .hand-title { font-family: 'Caveat', 'Playfair Display', serif; font-size: 76px; line-height: 1.0; color:#0f172a; margin-bottom:20px; }
          .hl-marker { background:#fde047; padding: 0 14px; border-radius: 10px; display:inline-block; }
          .note-body { font-size: 30px; line-height: 1.46; color:#1e293b; font-weight:500; }
          .sticky-pill { display:inline-flex; align-items:center; gap:10px; background:#fde047; color:#0f172a; padding:10px 24px; border-radius:999px; font-weight:800; font-size:22px; }
          .check-item { display:flex; align-items:center; gap:16px; background:#ffffff; border:2px solid #e2e8f0; border-radius:18px; padding:18px 24px; font-size:26px; font-weight:600; color:#0f172a; box-shadow:0 6px 14px rgba(15,23,42,0.06); }
        `
        : isColorBlock
        ? `
          .slide-root { background: #ffffff; padding: 54px; font-family: 'Plus Jakarta Sans', 'Inter', sans-serif; color: #111827; display:flex; flex-direction:column; justify-content:space-between; }
          .top-pill { display:flex; align-items:center; justify-content:space-between; }
          .brand-badge { background:#f1f5f9; color:${accent}; padding:10px 24px; border-radius:999px; font-weight:800; font-size:22px; display:inline-flex; align-items:center; gap:10px; }
          .page-num { background:${lime}; color:#0f172a; padding:10px 22px; border-radius:999px; font-weight:800; font-size:22px; }
          .hero-title { font-size: 64px; font-weight: 800; line-height: 1.05; letter-spacing: -0.025em; color:${accent}; }
          .hero-title-light { font-size: 58px; font-weight: 800; line-height: 1.06; letter-spacing: -0.025em; color:#ffffff; }
          .hl-lime { background:${lime}; color:#0f172a; padding: 2px 18px; border-radius: 999px; display:inline-block; }
          .card-lime { background:${lime}; border-radius:36px; padding:38px; color:#0f172a; }
          .card-purple { background:${accent}; border-radius:36px; padding:38px; color:#ffffff; }
          .pill-item { display:flex; align-items:center; gap:14px; background:#ffffff; color:#0f172a; padding:16px 22px; border-radius:999px; font-size:24px; font-weight:700; box-shadow:0 8px 20px rgba(15,23,42,0.08); }
          .step-pill { display:flex; align-items:center; gap:16px; background:#ffffff; color:#0f172a; padding:16px 24px; border-radius:999px; font-size:25px; font-weight:700; }
          .step-num { width:38px; height:38px; border-radius:999px; background:${accent}; color:#ffffff; display:inline-flex; align-items:center; justify-content:center; font-weight:800; font-size:20px; flex-shrink:0; }
          .footer-bar { display:flex; align-items:center; justify-content:space-between; padding-top:14px; }
          .foot-pill { background:${lime}; color:#0f172a; padding:10px 24px; border-radius:999px; font-weight:700; font-size:22px; }
          .cta-pill { background:${accent}; color:#ffffff; padding:14px 32px; border-radius:999px; font-weight:800; font-size:24px; display:inline-flex; align-items:center; gap:10px; }
        `
        : `
          .slide-root { background: #0b0f19; padding: 62px; font-family: 'Space Grotesk', 'Inter', sans-serif; color: #f8fafc; display:flex; flex-direction:column; justify-content:space-between; }
          .eyebrow { display:inline-flex; align-items:center; gap:10px; background: rgba(59,130,246,0.16); color: #93c5fd; border:1px solid rgba(96,165,250,0.45); padding:10px 22px; border-radius:999px; font-size:22px; font-weight:700; }
          .h1 { font-size: 62px; font-weight: 800; line-height: 1.2; letter-spacing: -0.02em; margin-top:20px; }
          .hl-neon { background:${lime}; color:#0f172a; padding: 6px 18px; border-radius: 14px; display:inline-block; line-height: 1.15; }
          .body-box { background:#111827; border:1px solid #273244; border-radius:28px; padding:34px; font-size:29px; line-height:1.45; color:#e2e8f0; }
          .bullet-row { display:flex; align-items:center; gap:14px; background:#161f33; border:1px solid #2a3954; border-radius:20px; padding:16px 22px; font-size:25px; font-weight:600; color:#f1f5f9; }
          .accent-cta { display:inline-flex; align-items:center; gap:10px; background:${lime}; color:#0f172a; padding:16px 34px; border-radius:999px; font-weight:800; font-size:24px; }
        `;

    const slides: Array<{ html: string; css?: string; headline: string; body: string; ctaLabel?: string; layout: string }> = [];
    for (let i = 0; i < count; i++) {
        const sp = plan[i];
        const asset = params.stockAssets.length > 0 ? params.stockAssets[i % params.stockAssets.length] : null;
        const cutoutAvailable = sp.needsCutout && asset;
        const imgTag = asset?.containerPath
            ? `<img src="file://${asset.containerPath}" style="width:100%; height:310px; object-fit:cover; object-position:50% 25%; border-radius:26px; display:block;" />`
            : '';

        let html = '';
        if (isScrapbook) {
            const rot = i % 2 === 0 ? '-1.1deg' : '1.0deg';
            const bulletsHtml = sp.bullets.length
                ? `<div style="display:flex; flex-direction:column; gap:14px; margin-top:20px;">${sp.bullets
                      .slice(0, 4)
                      .map((b) => `<div class="check-item">${renderInlineSvgIcon(sp.iconName, '#0f172a', 24)}<span>${escapeHtml(b)}</span></div>`)
                      .join('')}</div>`
                : '';

            html = `<div class="slide-root">
              <div class="sheet" style="transform:rotate(${rot});">
                ${i % 2 === 0 ? '<div class="clip"></div>' : '<div class="tape"></div>'}
                <div>
                  <div class="sticky-pill">${renderInlineSvgIcon(sp.iconName, '#0f172a', 22)}<span>${i === 0 ? brand : `Slide ${i + 1} / ${count}`}</span></div>
                  <h1 class="hand-title" style="margin-top:22px;">${highlightHeadlineHtml(sp.headline, sp.highlightPhrase, 'hl-marker')}</h1>
                  ${imgTag ? `<div style="margin:14px 0; border-radius:20px; overflow:hidden; border:6px solid #ffffff; box-shadow:0 12px 24px rgba(15,23,42,0.14);">${imgTag}</div>` : ''}
                  <p class="note-body">${escapeHtml(sp.body)}</p>
                  ${bulletsHtml}
                </div>
                <div style="display:flex; justify-content:space-between; align-items:center; font-size:24px; font-weight:700; color:#475569;">
                  <span>${handle}</span>
                  <span style="display:inline-flex; align-items:center; gap:8px;">${i === count - 1 ? 'Save & Share' : 'Swipe'} ${renderInlineSvgIcon('arrow', '#0f172a', 22)}</span>
                </div>
              </div>
            </div>`;
        } else if (isColorBlock) {
            if (i === 0) {
                html = `<div class="slide-root">
                  <div class="top-pill">
                    <span class="brand-badge">${renderInlineSvgIcon(sp.iconName, accent, 22)}<span>${brand}</span></span>
                    <span class="page-num">1 / ${count}</span>
                  </div>
                  <div style="margin:18px 0;">
                    <h1 class="hero-title">${highlightHeadlineHtml(sp.headline, sp.highlightPhrase, 'hl-lime')}</h1>
                  </div>
                  ${cutoutAvailable ? `<div style="position:relative; display:flex; align-items:flex-end; gap:24px;">
                    <img class="cutout" data-cutout="true" src="file:///workspace/assets/cutout-01.png" onerror="this.src='file://${asset!.containerPath}'; this.style.borderRadius='28px'; this.style.objectFit='cover';" style="width:360px; height:440px; object-fit:contain; object-position:bottom center; flex-shrink:0;" />
                    <div class="card-lime" style="flex:1; display:flex; flex-direction:column; gap:20px;">
                      <p style="font-size:28px; line-height:1.4; font-weight:600;">${escapeHtml(sp.body)}</p>
                      <div><span class="cta-pill">Swipe ${renderInlineSvgIcon('arrow', '#ffffff', 22)}</span></div>
                    </div>
                  </div>` : `<div class="card-lime" style="display:flex; flex-direction:column; gap:22px;">
                    ${imgTag}
                    <p style="font-size:30px; line-height:1.4; font-weight:600;">${escapeHtml(sp.body)}</p>
                  </div>`}
                  <div class="footer-bar">
                    <span class="foot-pill">${handle}</span>
                    <span style="font-size:22px; font-weight:800; color:${accent};">${count} Slides Guide</span>
                  </div>
                </div>`;
            } else if (i % 2 === 1 && sp.bullets.length >= 2) {
                html = `<div class="slide-root">
                  <div class="top-pill">
                    <span class="brand-badge">${renderInlineSvgIcon(sp.iconName, accent, 22)}<span>${brand}</span></span>
                    <span class="page-num">${i + 1} / ${count}</span>
                  </div>
                  <div style="margin:12px 0;">
                    <h1 class="hero-title" style="font-size:56px;">${highlightHeadlineHtml(sp.headline, sp.highlightPhrase, 'hl-lime')}</h1>
                  </div>
                  <div class="card-lime" style="display:flex; flex-direction:column; gap:18px;">
                    <p style="font-size:27px; line-height:1.38; font-weight:600; color:#0f172a;">${escapeHtml(sp.body)}</p>
                    <div style="display:flex; flex-direction:column; gap:14px;">
                      ${sp.bullets.slice(0, 4).map((b, bi) => `<div class="step-pill"><span class="step-num">${bi + 1}</span><span>${escapeHtml(b)}</span></div>`).join('')}
                    </div>
                  </div>
                  <div class="footer-bar">
                    <span class="foot-pill">${handle}</span>
                    <span style="font-size:22px; font-weight:700; color:#475569;">${i === count - 1 ? 'Save This Guide' : 'Next Slide ->'}</span>
                  </div>
                </div>`;
            } else if (i === count - 1) {
                html = `<div class="slide-root">
                  <div class="top-pill">
                    <span class="brand-badge">${renderInlineSvgIcon('sparkles', accent, 22)}<span>${brand}</span></span>
                    <span class="page-num">${count} / ${count}</span>
                  </div>
                  <div class="card-purple" style="display:flex; flex-direction:column; align-items:center; text-align:center; gap:26px; padding:56px 44px;">
                    <div style="width:92px; height:92px; border-radius:999px; background:${lime}; display:flex; align-items:center; justify-content:center;">
                      ${renderInlineSvgIcon('check', accent, 42)}
                    </div>
                    <h1 class="hero-title-light">${escapeHtml(sp.headline)}</h1>
                    <p style="font-size:29px; line-height:1.42; color:#e2e8f0; max-width:780px;">${escapeHtml(sp.body)}</p>
                    <span style="background:${lime}; color:#0f172a; padding:18px 42px; border-radius:999px; font-weight:800; font-size:26px; display:inline-flex; align-items:center; gap:12px;">Save For Later ${renderInlineSvgIcon('arrow', '#0f172a', 24)}</span>
                  </div>
                  <div class="footer-bar">
                    <span class="foot-pill">${handle}</span>
                    <span class="foot-pill">Bookmark & Share</span>
                  </div>
                </div>`;
            } else {
                html = `<div class="slide-root">
                  <div class="top-pill">
                    <span class="brand-badge">${renderInlineSvgIcon(sp.iconName, accent, 22)}<span>${brand}</span></span>
                    <span class="page-num">${i + 1} / ${count}</span>
                  </div>
                  <div class="card-purple" style="display:flex; flex-direction:column; gap:22px; flex:1; margin:22px 0; justify-content:space-between;">
                    <div>
                      <h1 class="hero-title-light">${highlightHeadlineHtml(sp.headline, sp.highlightPhrase, 'hl-lime')}</h1>
                      <p style="font-size:28px; line-height:1.42; color:#e2e8f0; margin-top:18px;">${escapeHtml(sp.body)}</p>
                    </div>
                    ${imgTag}
                    <div style="display:grid; grid-template-columns:1fr 1fr; gap:14px;">
                      ${sp.bullets.slice(0, 4).map((b) => `<div class="pill-item">${renderInlineSvgIcon('check', accent, 22)}<span style="font-size:22px;">${escapeHtml(b)}</span></div>`).join('')}
                    </div>
                  </div>
                  <div class="footer-bar">
                    <span class="foot-pill">${handle}</span>
                    <span class="cta-pill">Swipe -></span>
                  </div>
                </div>`;
            }
        } else {
            html = `<div class="slide-root">
              <div style="display:flex; justify-content:space-between; align-items:center;">
                <span class="eyebrow">${renderInlineSvgIcon(sp.iconName, '#93c5fd', 22)}<span>${brand}</span></span>
                <span class="eyebrow">${i + 1} / ${count}</span>
              </div>
              <div>
                <h1 class="h1">${highlightHeadlineHtml(sp.headline, sp.highlightPhrase, 'hl-neon')}</h1>
              </div>
              ${imgTag}
              <div class="body-box">
                <p>${escapeHtml(sp.body)}</p>
                ${sp.bullets.length ? `<div style="display:flex; flex-direction:column; gap:12px; margin-top:20px;">${sp.bullets.slice(0, 3).map((b) => `<div class="bullet-row">${renderInlineSvgIcon(sp.iconName, lime, 22)}<span>${escapeHtml(b)}</span></div>`).join('')}</div>` : ''}
              </div>
              <div style="display:flex; justify-content:space-between; align-items:center;">
                <span style="font-size:24px; color:#94a3b8;">${handle}</span>
                <span class="accent-cta">${i === count - 1 ? 'Save For Later' : 'Swipe ->'}</span>
              </div>
            </div>`;
        }

        slides.push({
            html,
            headline: sp.headline,
            body: sp.body,
            ctaLabel: i === count - 1 ? 'Save For Later' : 'Swipe ->',
            layout: sp.role,
        });
    }

    const panoramicSpreads: Array<{ leftIndex: number; html: string; css?: string }> = [];
    if (params.usePanoramic && count >= 2) {
        const firstAsset = params.stockAssets[0];
        const bgImg = firstAsset?.containerPath ? `url('file://${firstAsset.containerPath}')` : 'linear-gradient(135deg,#1d2b36,#0f172a)';
        const bridgeHeadline1 = escapeHtml(slides[0]?.headline || params.topicOrPrompt);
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
                  <div class="tape"></div>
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

const CAROUSEL_PROMPT_COLOR_PATTERNS: Array<{ pattern: RegExp; hex: string }> = [
    { pattern: /\b(crimson|rose|ruby)\b|\bred\b/i, hex: '#E11D48' },
    { pattern: /\b(purple|violet|lavender|lilac)\b/i, hex: '#7C3AED' },
    { pattern: /\b(pink|magenta|fuchsia)\b/i, hex: '#EC4899' },
    { pattern: /\b(gold|amber|yellow|mustard)\b/i, hex: '#D97706' },
    { pattern: /\b(cyan|teal|aqua|turquoise)\b/i, hex: '#0891B2' },
    { pattern: /\b(blue|cobalt|indigo|navy|sapphire)\b/i, hex: '#2563EB' },
    { pattern: /\b(orange|coral|terracotta|tangerine)\b/i, hex: '#F97316' },
    { pattern: /\b(green|emerald|mint|sage|lime)\b/i, hex: '#10B981' },
];

export function extractCarouselBrandIdentity(brandProfile: any): {
    brandName: string | null;
    primaryColor: string | null;
    secondaryColor: string | null;
    colors: string[];
    languageCode: string;
    scriptMode: string;
    languageLabel: string;
    languageDirective: string;
} {
    const meta = brandProfile?.metadata && typeof brandProfile.metadata === 'object' ? brandProfile.metadata : {};
    const metaBrand = meta?.brand && typeof meta.brand === 'object' ? meta.brand : {};
    // Project brand colors are deprecated — visual colors come strictly from templates, prompt, or neutral defaults.
    const primaryColor: string | null = null;
    const secondaryColor: string | null = null;
    const colors: string[] = [];
    const carLang = meta?.contentLanguages?.carousel && typeof meta.contentLanguages.carousel === 'object'
        ? meta.contentLanguages.carousel
        : { code: 'en', scriptMode: 'native', englishMixLevel: 'balanced' };
    const code = String(carLang.code || 'en').trim().toLowerCase();
    const scriptMode = String(carLang.scriptMode || 'native').trim().toLowerCase();
    const customName = String(carLang.customName || '').trim();
    const customStyle = String(carLang.customStyle || '').trim();

    let languageLabel = 'English';
    if (code === 'custom' && customName) {
        languageLabel = scriptMode === 'roman_mix' ? `${customName} (Roman Mix)` : customName;
    } else if (code === 'hi' || code === 'hi-latn' || code === 'hinglish') {
        languageLabel = scriptMode === 'roman_mix' || code === 'hi-latn' || code === 'hinglish' ? 'Hinglish' : 'Hindi';
    } else if (code !== 'en') {
        languageLabel = scriptMode === 'roman_mix' ? `${code.toUpperCase()} + English Mix` : code.toUpperCase();
    }

    const languageDirective =
        code === 'en' && !customName
            ? 'Write all slide copy, hooks, CTAs, and captions in crisp natural English.'
            : scriptMode === 'roman_mix' || code.endsWith('-latn') || code === 'hinglish'
            ? `Write ALL slide copy, hooks, and CTAs in ${languageLabel} (natural conversational mix using Roman/English script letters ONLY, never Devanagari/Indic Unicode). Keep @handles and hashtags crisp.`
            : `Write ALL slide copy, hooks, and CTAs strictly in ${languageLabel} (authentic native script; keep @handles and URLs intact).${customStyle ? ` Note: ${customStyle}` : ''}`;

    return {
        brandName: metaBrand?.brandName ? String(metaBrand.brandName) : null,
        primaryColor,
        secondaryColor,
        colors,
        languageCode: code,
        scriptMode,
        languageLabel,
        languageDirective,
    };
}

export function resolveCarouselBrandPolicyWorker(params: {
    hasTemplate: boolean;
    useBrandIdentity: boolean;
    topicOrPrompt: string;
    templateTokens?: any;
}): {
    colorSource: 'template' | 'prompt' | 'neutral';
    applyBrandColors: boolean;
    applyBrandLanguage: boolean;
    accentColor: string;
    secondaryColor: string;
} {
    const raw = String(params.topicOrPrompt || '');
    const hexes: string[] = [];
    for (const m of raw.matchAll(/#[0-9A-Fa-f]{6}\b/g)) {
        const up = m[0].toUpperCase();
        if (!hexes.includes(up)) hexes.push(up);
    }
    const namedHits: string[] = [];
    for (const entry of CAROUSEL_PROMPT_COLOR_PATTERNS) {
        if (entry.pattern.test(raw) && !namedHits.includes(entry.hex)) {
            namedHits.push(entry.hex);
        }
    }
    const promptColors = [...hexes, ...namedHits.filter((h) => !hexes.includes(h))];
    const hasThemeOverride = /\b(cream|beige|ivory|monochrome|black\s+and\s+white|b&w|noir|obsidian|charcoal|pastel|neon|sunset|midnight|studio\s+orange)\b/i.test(raw);
    const tokAccentRaw = params.templateTokens?.accentHex || params.templateTokens?.accent;
    const tokSecondaryRaw = params.templateTokens?.secondaryHex || params.templateTokens?.secondary;
    const tokAccent =
        typeof tokAccentRaw === 'string' && /^#[0-9A-Fa-f]{6}$/i.test(tokAccentRaw.trim())
            ? tokAccentRaw.trim().toUpperCase()
            : '#311B92';
    const tokSecondary =
        typeof tokSecondaryRaw === 'string' && /^#[0-9A-Fa-f]{6}$/i.test(tokSecondaryRaw.trim())
            ? tokSecondaryRaw.trim().toUpperCase()
            : '#B8EB48';

    if (params.hasTemplate) {
        return {
            colorSource: 'template',
            applyBrandColors: false,
            applyBrandLanguage: params.useBrandIdentity,
            accentColor: tokAccent,
            secondaryColor: tokSecondary,
        };
    }

    if (promptColors.length > 0 || hasThemeOverride) {
        return {
            colorSource: 'prompt',
            applyBrandColors: false,
            applyBrandLanguage: params.useBrandIdentity,
            accentColor: promptColors[0] || '#311B92',
            secondaryColor: promptColors[1] || promptColors[0] || '#B8EB48',
        };
    }

    return {
        colorSource: 'neutral',
        applyBrandColors: false,
        applyBrandLanguage: params.useBrandIdentity,
        accentColor: '#311B92',
        secondaryColor: '#B8EB48',
    };
}

function buildCarouselShellScript(): string {
    return `#!/usr/bin/env bash
set -euo pipefail
mkdir -p /workspace/carousel /workspace/out /workspace/assets /workspace/references /tmp/.cache
export XDG_CACHE_HOME="/tmp/.cache"
export NODE_PATH="/opt/carousel-tools/node_modules:/opt/carousel-runtime/node_modules"

cd /workspace/carousel

# Run surgical Director Plan -> emits /workspace/carousel_director_plan.json & /workspace/carousel_prompt.txt
if [ -x /usr/local/bin/carousel-director ]; then
  /usr/local/bin/carousel-director --plan --with-prompt || true
fi

DIRECTOR_ROUTE=$(node -e "try{console.log(JSON.parse(require('fs').readFileSync('/workspace/carousel_director_plan.json','utf8')).executionRoute||'agentic_custom')}catch{console.log('agentic_custom')}" 2>/dev/null || echo "agentic_custom")
PASS4_MODE=$(node -e "try{console.log(JSON.parse(require('fs').readFileSync('/workspace/carousel_director_plan.json','utf8')).pass4Mode||'on_qa_failure_only')}catch{console.log('on_qa_failure_only')}" 2>/dev/null || echo "on_qa_failure_only")
DIRECTOR_CUTOUTS=$(node -e "try{console.log(JSON.parse(require('fs').readFileSync('/workspace/carousel_director_plan.json','utf8')).useCutouts?'1':'0')}catch{console.log('\${USE_CUTOUTS:-1}')}" 2>/dev/null || echo "\${USE_CUTOUTS:-1}")
ONLY_IDX_ARG=""
if [ -n "\${REGENERATE_SLIDE_INDEX:-}" ]; then
  ONLY_IDX_ARG="--only-index \${REGENERATE_SLIDE_INDEX}"
fi
NO_PDF_ARG=""
if [ "\${GENERATE_PDF:-1}" = "0" ]; then
  NO_PDF_ARG="--no-pdf"
fi

# Restore cached cutouts from capsule if available
if [ -d /workspace/carousel/cutouts ]; then
  cp -rn /workspace/carousel/cutouts/*.png /workspace/assets/ 2>/dev/null || true
fi

# Single batched Python focal crop for stock/library visuals
if [ -s /workspace/assets/crop_manifest.json ] && [ -x /usr/local/bin/carousel-crop ]; then
  /usr/local/bin/carousel-crop --batch-manifest /workspace/assets/crop_manifest.json || true
fi

# Run rembg cutout ONLY when Director + Tool Overrides permit cutouts
if [ "$DIRECTOR_CUTOUTS" = "1" ] && [ -s /workspace/assets/stock-01.jpg ] && [ ! -s /workspace/assets/cutout-01.png ]; then
  /usr/local/bin/carousel-cutout --input /workspace/assets/stock-01.jpg --output /workspace/assets/cutout-01.png --sticker-border || true
fi

PROMPT_FILE="/workspace/carousel_prompt.txt"
if [ ! -s "$PROMPT_FILE" ]; then
  cat <<'EOF' > "$PROMPT_FILE"
TRIMQA CAROUSEL STUDIO: Read /workspace/CAROUSEL_REQUEST.json, /workspace/CAROUSEL_PLAN.json, and /workspace/assets/manifest.json. Write valid /workspace/carousel/slides-html.json and run /usr/local/bin/render-carousel-deck --input /workspace/carousel/slides-html.json --out /workspace/out --width "$CAROUSEL_WIDTH" --height "$CAROUSEL_HEIGHT" --scale 2
EOF
fi

AGENT_EXIT=0
CLI_PRODUCED_HTML=0
set +e
if [ "\${AGENT_PROVIDER:-}" = "FALLBACK_RENDER" ] || [ "$DIRECTOR_ROUTE" = "fast_deterministic" ]; then
  AGENT_EXIT=0
else
  /usr/local/bin/run-agent-cli --provider "\${AGENT_PROVIDER:-}" --prompt-file "$PROMPT_FILE" --trust-dir /workspace/carousel
  AGENT_EXIT=$?
fi
set -e

if [ "$AGENT_EXIT" -ne 0 ]; then
  # Only exit immediately for failover when a backup CLI account exists; otherwise recover inside the SAME container
  if [ "\${HAS_BACKUP_CLI:-0}" = "1" ] || [ ! -s /workspace/carousel/fallback-slides-html.json ]; then
    exit "$AGENT_EXIT"
  fi
  echo "SAME_CONTAINER_CLI_EXIT_FALLBACK=1" > /workspace/out/fallback_used.flag
fi

if [ -s /workspace/carousel/slides-slots.json ] && [ ! -s /workspace/carousel/slides-html.json ]; then
  cp /workspace/carousel/slides-slots.json /workspace/carousel/slides-html.json
fi

if [ "$AGENT_EXIT" -eq 0 ] && [ -s /workspace/carousel/slides-html.json ]; then
  CLI_PRODUCED_HTML=1
elif [ -s /workspace/carousel/fallback-slides-html.json ]; then
  cp /workspace/carousel/fallback-slides-html.json /workspace/carousel/slides-html.json
fi

if [ ! -s /workspace/out/slide-01.png ] && [ -z "$ONLY_IDX_ARG" ]; then
  /usr/local/bin/render-carousel-deck --input /workspace/carousel/slides-html.json --out /workspace/out --width "$CAROUSEL_WIDTH" --height "$CAROUSEL_HEIGHT" --scale 2 $NO_PDF_ARG
elif [ -n "$ONLY_IDX_ARG" ]; then
  /usr/local/bin/render-carousel-deck --input /workspace/carousel/slides-html.json --out /workspace/out --width "$CAROUSEL_WIDTH" --height "$CAROUSEL_HEIGHT" --scale 2 $ONLY_IDX_ARG $NO_PDF_ARG
fi

# Pass 4 Repair ONLY runs when QA failed (overflow/contrast/broken img/overlap) OR when building a new custom template from references (build_template)
if [ "\${AGENT_PROVIDER:-}" != "FALLBACK_RENDER" ] && [ "$CLI_PRODUCED_HTML" = "1" ] && [ "$PASS4_MODE" != "skip" ] && [ -s /workspace/out/qa-report.json ]; then
  HAS_FAILURES=$(node -e "try{const r=JSON.parse(require('fs').readFileSync('/workspace/out/qa-report.json','utf8')); const over=Array.isArray(r.slides)&&r.slides.some(s=>s.cutoutOverlapCount>0); console.log((r.hasFailures||over)?'1':'0')}catch{console.log('0')}" 2>/dev/null || echo "0")
  if [ "$HAS_FAILURES" = "1" ] || [ "$PASS4_MODE" = "always_compare_refs" ]; then
    REPAIR_PROMPT="/workspace/carousel_repair_prompt.txt"
    cat <<'EOF2' > "$REPAIR_PROMPT"
Pass 4 Visual QA Repair: Fix any brokenImageCount/contrastFailCount/overflowX/overflowY/cutoutOverlapCount in /workspace/out/qa-report.json and verify /workspace/carousel/slides-html.json matches any /workspace/references/ref-*.png, then re-run /usr/local/bin/render-carousel-deck --input /workspace/carousel/slides-html.json --out /workspace/out --width "$CAROUSEL_WIDTH" --height "$CAROUSEL_HEIGHT" --scale 2
EOF2
    set +e
    /usr/local/bin/run-agent-cli --provider "\${AGENT_PROVIDER:-}" --prompt-file "$REPAIR_PROMPT" --trust-dir /workspace/carousel || true
    set -e
    /usr/local/bin/render-carousel-deck --input /workspace/carousel/slides-html.json --out /workspace/out --width "$CAROUSEL_WIDTH" --height "$CAROUSEL_HEIGHT" --scale 2 $ONLY_IDX_ARG $NO_PDF_ARG || true
  fi
fi

# Same-container automatic broken-image recovery (eliminates spawning a 2nd Docker container!)
if [ -s /workspace/out/qa-report.json ] && [ -s /workspace/carousel/fallback-slides-html.json ]; then
  HAS_BROKEN=$(node -e "try{const r=JSON.parse(require('fs').readFileSync('/workspace/out/qa-report.json','utf8')); console.log(Array.isArray(r.slides)&&r.slides.some(s=>Number(s.brokenImageCount||0)>0)?'1':'0')}catch{console.log('0')}" 2>/dev/null || echo "0")
  if [ "$HAS_BROKEN" = "1" ]; then
    echo "SAME_CONTAINER_FALLBACK=1" > /workspace/out/fallback_used.flag
    cp /workspace/carousel/fallback-slides-html.json /workspace/carousel/slides-html.json
    /usr/local/bin/render-carousel-deck --input /workspace/carousel/slides-html.json --out /workspace/out --width "$CAROUSEL_WIDTH" --height "$CAROUSEL_HEIGHT" --scale 2 $NO_PDF_ARG
  fi
fi

if [ "$CLI_PRODUCED_HTML" = "0" ] && [ "\${AGENT_PROVIDER:-}" != "FALLBACK_RENDER" ]; then
  echo "EMPTY_CLI_FALLBACK=1" > /workspace/out/fallback_used.flag
fi
`;
}

export async function tryInProcessFastCarouselRender(params: {
    workspaceDir: string;
    carouselDir: string;
    outDir: string;
    width: number;
    height: number;
    generatePdf?: boolean;
    onlyIndex?: number | null;
}): Promise<boolean> {
    if (process.env.CAROUSEL_FAST_INPROCESS === '0') return false;
    const chromeCandidates = [
        process.env.CHROME_PATH,
        '/usr/bin/chromium',
        '/usr/bin/chromium-browser',
        '/usr/bin/google-chrome',
    ].filter((c): c is string => Boolean(c && fs.existsSync(c)));
    if (chromeCandidates.length === 0) return false;
    const scriptPath = path.resolve(__dirname, '../sandbox/render-carousel-deck.mjs');
    if (!fs.existsSync(scriptPath)) return false;

    const rawInputPath = path.join(params.carouselDir, 'fallback-slides-html.json');
    if (!fs.existsSync(rawInputPath)) return false;
    const hostInputPath = path.join(params.carouselDir, 'fallback-slides-host.json');
    const hostWorkspacePrefix = `file://${params.workspaceDir.replace(/\\/g, '/').replace(/\/+$/, '')}/`;
    const rawJsonText = await fs.promises.readFile(rawInputPath, 'utf8');
    const rewrittenJsonText = rawJsonText
        .replaceAll('file:///workspace/', hostWorkspacePrefix)
        .replaceAll('"/workspace/', `"${params.workspaceDir.replace(/\\/g, '/').replace(/\/+$/, '')}/`);
    await fs.promises.writeFile(hostInputPath, rewrittenJsonText, 'utf8');

    const onlyIdx =
        typeof params.onlyIndex === 'number' && Number.isInteger(params.onlyIndex) && params.onlyIndex >= 0
            ? params.onlyIndex
            : null;

    const args = [
        scriptPath,
        '--input', hostInputPath,
        '--out', params.outDir,
        '--width', String(params.width),
        '--height', String(params.height),
        '--scale', '2',
        ...(onlyIdx !== null ? ['--only-index', String(onlyIdx)] : []),
        ...(params.generatePdf === false ? ['--no-pdf'] : []),
    ];
    const code = await new Promise<number>((resolve) => {
        const proc = spawn('node', args, {
            cwd: params.workspaceDir,
            env: { ...process.env, CHROME_PATH: chromeCandidates[0] },
            stdio: 'ignore',
        });
        const t = setTimeout(() => { try { proc.kill('SIGKILL'); } catch {} resolve(124); }, 45_000);
        proc.on('close', (c) => { clearTimeout(t); resolve(typeof c === 'number' ? c : 1); });
        proc.on('error', () => { clearTimeout(t); resolve(1); });
    });
    const expectedPng = onlyIdx !== null
        ? path.join(params.outDir, `slide-${String(onlyIdx + 1).padStart(2, '0')}.png`)
        : path.join(params.outDir, 'slide-01.png');
    if (code !== 0 || !fs.existsSync(expectedPng)) return false;

    const qaPath = path.join(params.outDir, 'qa-report.json');
    if (fs.existsSync(qaPath)) {
        try {
            const qa = JSON.parse(await fs.promises.readFile(qaPath, 'utf8'));
            const slides = Array.isArray(qa?.slides) ? qa.slides : [];
            if (slides.some((s: any) => Number(s?.brokenImageCount || 0) > 0)) {
                return false;
            }
        } catch {
            // If QA report cannot be parsed, let Docker fallback handle if needed
        }
    }
    return true;
}

async function runContainerCarouselPass(params: {
    session: any;
    account: any | null;
    workspaceDir: string;
    homeDir: string;
    outDir: string;
    width: number;
    height: number;
    generatePdf?: boolean;
    hasBackupCli?: boolean;
}): Promise<{
    code: number;
    logs: string;
    updatedCredentialBundle?: { encrypted: string; keyId: string } | null;
}> {
    const { session, account, workspaceDir, homeDir, outDir, width, height, generatePdf = true, hasBackupCli = false } = params;
    let env: Record<string, string> = {
        CAROUSEL_WIDTH: String(width),
        CAROUSEL_HEIGHT: String(height),
        USE_CUTOUTS: session.useCutouts !== false ? '1' : '0',
        GENERATE_PDF: generatePdf ? '1' : '0',
        HAS_BACKUP_CLI: hasBackupCli ? '1' : '0',
        AGENT_PROVIDER: 'FALLBACK_RENDER',
    };
    if (session.kind === 'regenerate_slide' && Number.isInteger(session.regenerateSlideIndex)) {
        env.REGENERATE_SLIDE_INDEX = String(session.regenerateSlideIndex);
    }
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

    const res = await runDockerContainer(dockerArgs, CAROUSEL_TIMEOUT_MS, containerName, outDir, undefined, undefined, 'fast');

    let updatedCredentialBundle: { encrypted: string; keyId: string } | null = null;
    if (credMaterial && origBundle && aad) {
        const refreshed = await credMaterial.captureUpdatedBundle(homeDir, origBundle).catch(() => null);
        if (refreshed) {
            updatedCredentialBundle = encryptCredentialBundle(refreshed, aad);
        }
    }

    return { ...res, updatedCredentialBundle };
}

function formatCarouselFolderName(date: Date = new Date()): string {
    const pad = (n: number) => String(n).padStart(2, '0');
    return `Carousel - ${date.getUTCFullYear()}-${pad(date.getUTCMonth() + 1)}-${pad(date.getUTCDate())} ${pad(date.getUTCHours())}:${pad(date.getUTCMinutes())}`;
}

async function notifyCarouselBackend(sessionId: string): Promise<void> {
    const baseUrl = (process.env.BACKEND_INTERNAL_URL || '').trim().replace(/\/+$/, '');
    const secret = (process.env.RENDER_WORKER_SECRET || '').trim();
    if (!baseUrl || !secret) return;
    try {
        await fetch(`${baseUrl}/internal/carousel/sessions/${encodeURIComponent(sessionId)}/notify`, {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json',
                'x-render-worker-secret': secret,
            },
            body: JSON.stringify({ sessionId }),
            signal: AbortSignal.timeout(10_000),
        });
    } catch {
        // Non-fatal
    }
}

export async function processCarouselSession(prisma: any, session: any): Promise<void> {
    activeCarouselJobs++;
    activeCarouselSessionIds.add(String(session.id));
    const baseDir = await fs.promises.mkdtemp(path.join(os.tmpdir(), `trimqa-carousel-${session.id}-`));
    const workspaceDir = path.join(baseDir, 'workspace');
    const assetsDir = path.join(workspaceDir, 'assets');
    const referencesDir = path.join(workspaceDir, 'references');
    const carouselDir = path.join(workspaceDir, 'carousel');
    const outDir = path.join(workspaceDir, 'out');
    const homeDir = path.join(baseDir, 'home');

    try {
        await fs.promises.mkdir(assetsDir, { recursive: true, mode: 0o755 });
        await fs.promises.mkdir(referencesDir, { recursive: true, mode: 0o755 });
        await fs.promises.mkdir(carouselDir, { recursive: true, mode: 0o755 });
        await fs.promises.mkdir(outDir, { recursive: true, mode: 0o755 });
        await fs.promises.mkdir(homeDir, { recursive: true, mode: 0o755 });

        const scopedProjectId = String(session.projectId || '').trim();
        const isSquare = session.format === 'square';
        const width = 1080;
        const height = isSquare ? 1080 : 1350;
        const effectiveSlideCount = session.kind === 'build_template' ? 6 : Math.max(2, Math.min(12, Number(session.slideCount || 6)));

        const [project, brandProfile, socialAcc, projectAccounts, memoryRows, dbTemplateRow, libImageRows, capsuleRow] = await Promise.all([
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
            prisma.studioMediaAsset?.findMany?.({
                where: {
                    userId: session.userId,
                    projectId: scopedProjectId,
                    type: 'image',
                    deletedAt: null,
                    compressionStatus: 'ready',
                    r2Url: { not: null },
                },
                orderBy: { updatedAt: 'desc' },
                take: 10,
                select: { id: true, name: true, r2Url: true },
            }).catch(() => []),
            session.templateId && typeof prisma.carouselTemplateCapsule?.findUnique === 'function'
                ? prisma.carouselTemplateCapsule
                      .findUnique({
                          where: {
                              userId_projectId_templateId: {
                                  userId: session.userId,
                                  projectId: scopedProjectId,
                                  templateId: String(session.templateId),
                              },
                          },
                      })
                      .catch(() => null)
                : Promise.resolve(null),
        ]);

        // Resolve sys_* Official Flagship Templates even when they do not have a Postgres row
        const flagshipTpl = session.templateId ? findFlagshipTemplate(String(session.templateId)) : null;
        const templateRow: any = dbTemplateRow || (flagshipTpl
            ? {
                  id: flagshipTpl.id,
                  name: flagshipTpl.name,
                  category: flagshipTpl.category,
                  archetypeKey: flagshipTpl.archetypeKey,
                  renderTier: flagshipTpl.renderTier,
                  description: flagshipTpl.description,
                  designTokensJson: flagshipTpl.designTokens,
                  supportsCutouts: flagshipTpl.supportsCutouts,
                  supportsPanoramic: flagshipTpl.supportsPanoramic,
                  useBrandIdentity: true,
                  defaultSkillIds: flagshipTpl.defaultSkillIds,
                  generatePdf: flagshipTpl.generatePdf,
                  htmlTemplate: null,
                  cssTemplate: null,
              }
            : null);

        // Hydrate Private (userId, projectId, templateId) Carousel Capsule from dedicated NVMe LRU or R2
        const activeTemplateId = templateRow ? String(templateRow.id) : session.templateId ? String(session.templateId) : '';
        if (
            capsuleRow &&
            activeTemplateId &&
            typeof capsuleRow.capsuleR2Key === 'string' &&
            capsuleRow.capsuleR2Key === buildExpectedCarouselCapsuleR2Key(session.userId, scopedProjectId, activeTemplateId)
        ) {
            const cacheDir = resolveDefaultCarouselCapsuleCacheDir();
            const safeTpl = activeTemplateId.replace(/[^a-zA-Z0-9._-]/g, '_');
            const scopedPid = (scopedProjectId || '_root').replace(/[^a-zA-Z0-9._-]/g, '_');
            const sha = String(capsuleRow.capsuleSha256 || 'latest').replace(/[^a-zA-Z0-9._-]/g, '_');
            const cachedTar = path.join(cacheDir, session.userId, scopedPid, `car_${safeTpl}_${sha}.tar.gz`);
            let sourceTar: string | null = null;
            if (fs.existsSync(cachedTar)) {
                const c = await verifyTarGzSafe(cachedTar, sha);
                if (c.ok) {
                    sourceTar = cachedTar;
                    await fs.promises.utimes(cachedTar, new Date(), new Date()).catch(() => {});
                } else {
                    await fs.promises.rm(cachedTar, { force: true }).catch(() => {});
                }
            }
            if (!sourceTar) {
                const tmpTar = `${cachedTar}.tmp_${process.pid}_${Date.now()}`;
                try {
                    await fs.promises.mkdir(path.dirname(cachedTar), { recursive: true, mode: 0o700 });
                    await downloadArtifactFromR2(capsuleRow.capsuleR2Key, tmpTar);
                    const dl = await verifyTarGzSafe(tmpTar, sha !== 'latest' ? sha : undefined);
                    if (dl.ok && dl.actualSha) {
                        const targetTar = path.join(cacheDir, session.userId, scopedPid, `car_${safeTpl}_${dl.actualSha}.tar.gz`);
                        await fs.promises.rename(tmpTar, targetTar);
                        sourceTar = targetTar;
                        pruneCapsuleCacheLru(cacheDir);
                    } else {
                        await fs.promises.rm(tmpTar, { force: true }).catch(() => {});
                    }
                } catch {
                    await fs.promises.rm(tmpTar, { force: true }).catch(() => {});
                }
            }
            if (sourceTar) {
                await new Promise<void>((resolve) => {
                    const u = spawn('tar', ['--no-same-owner', '-xzf', sourceTar!, '-C', workspaceDir], { stdio: 'ignore' });
                    u.on('close', () => resolve());
                    u.on('error', () => resolve());
                });
                const capsuleCutouts = path.join(carouselDir, 'cutouts');
                if (fs.existsSync(capsuleCutouts)) {
                    const cFiles = await fs.promises.readdir(capsuleCutouts).catch(() => []);
                    for (const cf of cFiles) {
                        if (/\.png$/i.test(cf)) {
                            await fs.promises.copyFile(path.join(capsuleCutouts, cf), path.join(assetsDir, cf)).catch(() => {});
                        }
                    }
                }
            }
        }

        const refUrls = Array.isArray(session.referenceAssetUrlsJson) ? session.referenceAssetUrlsJson : [];
        const attachedIds = Array.isArray(session.libraryAssetIdsJson) ? session.libraryAssetIdsJson.map(String) : [];

        // Pass 1: Research & Per-Slide Plan
        await safeUpdateSession(prisma, session.id, {
            status: 'researching',
            progressPercent: 14,
            progressMessage: 'Pass 1: Planning hooks, slide queries & layout rhythm...',
        });
        const plan = buildCarouselResearchPlan({
            topicOrPrompt: String(session.topicOrPrompt || 'minimalist social creator'),
            slideCount: effectiveSlideCount,
            useCutouts: session.useCutouts !== false,
            hasReferences: refUrls.length > 0,
            brandAudience: brandProfile?.targetAudience ? String(brandProfile.targetAudience) : undefined,
            brandTone: brandProfile?.tone ? String(brandProfile.tone) : undefined,
        });
        await fs.promises.writeFile(path.join(workspaceDir, 'CAROUSEL_PLAN.json'), JSON.stringify(plan, null, 2), 'utf8');

        // Pass 2: Stock + Library Sourcing (preserving parent session stock assets verbatim on regenerate_slide)
        await safeUpdateSession(prisma, session.id, {
            status: 'sourcing_assets',
            progressPercent: 28,
            progressMessage:
                session.kind === 'regenerate_slide'
                    ? 'Pass 2: Restoring slide assets for surgical update...'
                    : 'Pass 2: Curating Pexels, Pixabay, Openverse & Library visuals...',
        });

        let stockAssets: HostStockAsset[] = [];
        let referenceAssets: HostStockAsset[] = [];
        const priorStock: any[] = session.kind === 'regenerate_slide' && Array.isArray(session.stockAssetsJson) ? session.stockAssetsJson : [];
        if (session.kind === 'regenerate_slide' && priorStock.length > 0) {
            const regenPool = 4;
            const regenIndexed = priorStock
                .map((st, idx) => ({ st, idx, url: String(st?.url || '').trim() }))
                .filter((x) => Boolean(x.url));
            const regenMap = new Map<number, HostStockAsset>();
            for (let s = 0; s < regenIndexed.length; s += regenPool) {
                await Promise.all(
                    regenIndexed.slice(s, s + regenPool).map(async ({ st, idx, url }) => {
                        const fileName = `stock-${String(idx + 1).padStart(2, '0')}.jpg`;
                        const localFile = path.join(assetsDir, fileName);
                        if (await safeDownloadToFile(url, localFile)) {
                            regenMap.set(idx, {
                                sourceId: String(st.sourceId || `restored:${idx + 1}`),
                                provider: (st.provider || 'library') as any,
                                title: String(st.title || `Slide Asset ${idx + 1}`),
                                url,
                                attribution: String(st.attribution || ''),
                                license: String(st.license || 'Verified'),
                                localFile,
                                containerPath: `/workspace/assets/${fileName}`,
                                width: Number(st.width || 1080),
                                height: Number(st.height || 1350),
                            });
                        }
                    }),
                );
            }
            for (const x of regenIndexed) {
                const hit = regenMap.get(x.idx);
                if (hit) stockAssets.push(hit);
            }
            const refOut = await fetchHostStockAssets({
                query: plan.coreTopic,
                count: 0,
                orientation: isSquare ? 'square' : 'portrait',
                assetsDir,
                referencesDir,
                referenceUrls: refUrls,
            });
            referenceAssets = refOut.referenceAssets;
        } else {
            const orderedLibRows = [...(libImageRows || [])].sort((a: any, b: any) => {
                const ia = attachedIds.includes(String(a.id)) ? -1 : 1;
                const ib = attachedIds.includes(String(b.id)) ? -1 : 1;
                return ia - ib;
            });
            const fetched = await fetchHostStockAssets({
                query: plan.coreTopic,
                queries: plan.queries,
                count: session.useStockPhotos === false ? 0 : Math.min(effectiveSlideCount, 6),
                orientation: isSquare ? 'square' : 'portrait',
                assetsDir,
                referencesDir,
                referenceUrls: refUrls,
                libraryImages: orderedLibRows.map((r: any) => ({
                    id: String(r.id),
                    title: String(r.name || 'Library Image'),
                    url: String(r.r2Url || ''),
                })),
            });
            stockAssets = fetched.stockAssets;
            referenceAssets = fetched.referenceAssets;
        }

        await fs.promises.writeFile(
            path.join(assetsDir, 'manifest.json'),
            JSON.stringify({ stockAssets, referenceAssets }, null, 2),
            'utf8'
        );

        // Emit batch crop manifest for single-call carousel-crop --batch-manifest in container
        if (stockAssets.length > 0) {
            const cropManifest = stockAssets.map((sa, idx) => ({
                input: sa.containerPath,
                output: sa.containerPath,
                width: Math.min(width, 960),
                height: isSquare ? 720 : 860,
                focus: plan.slides[idx]?.cropFocus || 'upper_third',
                radius: 0,
            }));
            await fs.promises.writeFile(
                path.join(assetsDir, 'crop_manifest.json'),
                JSON.stringify(cropManifest, null, 2),
                'utf8'
            );
        }

        const brandIdentity = extractCarouselBrandIdentity(brandProfile);
        const useBrandIdentity =
            session.useBrandIdentity !== undefined
                ? session.useBrandIdentity !== false
                : templateRow?.useBrandIdentity !== false;
        const hasTemplate = Boolean(templateRow) || refUrls.length > 0;
        const colorPolicy = resolveCarouselBrandPolicyWorker({
            hasTemplate,
            useBrandIdentity,
            topicOrPrompt: [String(session.topicOrPrompt || ''), String(templateRow?.colorGuidelines || '')].filter(Boolean).join(' '),
            templateTokens: templateRow?.designTokensJson,
        });
        const archetypeKey = templateRow?.archetypeKey || 'editorial_bold';
        const effectiveRenderTier = String(session.renderTier || templateRow?.renderTier || 'pro_visual').toLowerCase();
        const effectiveBrandName = brandIdentity.brandName || String(project?.name || 'Trimqa');
        const fallbackDeck = buildDeterministicFallbackDeck({
            topicOrPrompt: String(session.topicOrPrompt || ''),
            archetypeKey,
            slideCount: effectiveSlideCount,
            format: isSquare ? 'square' : 'portrait',
            brandName: effectiveBrandName,
            handle: socialAcc?.username ? `@${String(socialAcc.username).replace(/^@/, '')}` : `@${effectiveBrandName.toLowerCase().replace(/\s+/g, '')}`,
            accentColor: colorPolicy.accentColor,
            secondaryColor: colorPolicy.secondaryColor,
            stockAssets,
            usePanoramic: Boolean(session.usePanoramic),
            planSlides: plan.slides,
            templateTokens: templateRow?.designTokensJson,
            customHtmlTemplate: templateRow?.htmlTemplate || null,
            customCssTemplate: templateRow?.cssTemplate || null,
        });

        await fs.promises.writeFile(
            path.join(carouselDir, 'fallback-slides-html.json'),
            JSON.stringify(fallbackDeck, null, 2),
            'utf8'
        );

        // Extract existing slides + globalCss cleanly for single-slide regeneration
        const rawSpec: any = session.slidesSpecJson;
        const parsedExistingSlides = Array.isArray(rawSpec)
            ? rawSpec
            : Array.isArray(rawSpec?.slides)
            ? rawSpec.slides
            : [];
        const parsedExistingCss =
            !Array.isArray(rawSpec) && typeof rawSpec?.globalCss === 'string'
                ? rawSpec.globalCss
                : String(templateRow?.cssTemplate || fallbackDeck.globalCss || '');

        if (session.kind === 'regenerate_slide' && parsedExistingSlides.length > 0) {
            const regenIdx = Number.isInteger(session.regenerateSlideIndex)
                ? Number(session.regenerateSlideIndex)
                : 0;
            const patchedSlides = buildPatchedRegenerateSlides({
                existingSlides: parsedExistingSlides,
                fallbackSlides: Array.isArray(fallbackDeck?.slides) ? fallbackDeck.slides : [],
                regenerateIndex: regenIdx,
                instruction: String(session.topicOrPrompt || '').trim(),
            });
            await fs.promises.writeFile(
                path.join(carouselDir, 'fallback-slides-html.json'),
                JSON.stringify(
                    {
                        globalCss: parsedExistingCss,
                        slides: patchedSlides,
                    },
                    null,
                    2,
                ),
                'utf8',
            );
        }

        const requestPayload: Record<string, any> = {
            kind: session.kind,
            mode: session.mode,
            renderTier: effectiveRenderTier,
            topicOrPrompt: session.topicOrPrompt,
            format: session.format,
            width,
            height,
            slideCount: effectiveSlideCount,
            regenerateSlideIndex: Number.isInteger(session.regenerateSlideIndex) ? session.regenerateSlideIndex : null,
            useStockPhotos: session.useStockPhotos !== false,
            useCutouts: session.useCutouts !== false,
            usePanoramic: Boolean(session.usePanoramic),
            useBrandIdentity,
            generatePdf: templateRow?.generatePdf !== false,
            defaultSkillIds: Array.isArray(templateRow?.defaultSkillIds) ? templateRow.defaultSkillIds : [],
            toolOverrides: templateRow?.toolOverridesJson && typeof templateRow.toolOverridesJson === 'object' ? templateRow.toolOverridesJson : {},
            capsuleHint: {
                hasCapsule: Boolean(capsuleRow && Number(capsuleRow.renderCount || 0) > 0),
                renderCount: Number(capsuleRow?.renderCount || 0),
            },
            stylePolicy: {
                useBrandIdentity,
                colorSource: colorPolicy.colorSource,
                applyBrandColors: colorPolicy.applyBrandColors,
                applyBrandLanguage: colorPolicy.applyBrandLanguage,
                resolvedPrimaryColor: colorPolicy.accentColor,
                resolvedSecondaryColor: colorPolicy.secondaryColor,
            },
            template: templateRow
                ? {
                      id: templateRow.id,
                      name: templateRow.name,
                      category: templateRow.category,
                      archetypeKey: templateRow.archetypeKey,
                      renderTier: effectiveRenderTier,
                      colorGuidelines: templateRow.colorGuidelines || '',
                      supportsCutouts: templateRow.supportsCutouts !== false,
                      supportsPanoramic: Boolean(templateRow.supportsPanoramic),
                      designTokensJson: templateRow.designTokensJson,
                      htmlTemplate: templateRow.htmlTemplate,
                      cssTemplate: templateRow.cssTemplate,
                  }
                : null,
            brand: {
                name: useBrandIdentity ? effectiveBrandName : 'Creator',
                handle: useBrandIdentity ? (socialAcc?.username || '') : '',
                tone: useBrandIdentity ? (brandProfile?.tone || 'clear, confident, crisp') : 'clear, confident, crisp',
                audience: useBrandIdentity ? (brandProfile?.targetAudience || '') : '',
                forbiddenWords: useBrandIdentity && Array.isArray(brandProfile?.forbiddenWords) ? brandProfile.forbiddenWords : [],
                standardCtas: useBrandIdentity && Array.isArray(brandProfile?.standardCtas) ? brandProfile.standardCtas : [],
                primaryColor: colorPolicy.applyBrandColors ? brandIdentity.primaryColor : null,
                secondaryColor: colorPolicy.applyBrandColors ? brandIdentity.secondaryColor : null,
                colors: colorPolicy.applyBrandColors ? brandIdentity.colors : [],
                languageCode: colorPolicy.applyBrandLanguage ? brandIdentity.languageCode : 'prompt',
                languageLabel: colorPolicy.applyBrandLanguage ? brandIdentity.languageLabel : 'Prompt Language',
                languageDirective: colorPolicy.applyBrandLanguage ? brandIdentity.languageDirective : null,
            },
            creativeMemory: (memoryRows || []).map((m: any) => String(m.text || '')).filter(Boolean).slice(0, 10),
            existingSlides: parsedExistingSlides,
            existingGlobalCss: parsedExistingCss,
        };

        await fs.promises.writeFile(
            path.join(workspaceDir, 'CAROUSEL_REQUEST.json'),
            JSON.stringify(requestPayload, null, 2),
            'utf8'
        );

        const directorPlan = buildCarouselDirectorPlan({
            request: requestPayload,
            plan,
            hasCapsule: fs.existsSync(path.join(carouselDir, 'TEMPLATE_MEMORY.md')) || Boolean(requestPayload.capsuleHint.hasCapsule),
            capsuleRenderCount: Number(requestPayload.capsuleHint.renderCount || 0),
        });
        await fs.promises.writeFile(
            path.join(workspaceDir, 'carousel_director_plan.json'),
            JSON.stringify(directorPlan, null, 2),
            'utf8'
        );
        await fs.promises.writeFile(
            path.join(workspaceDir, 'carousel_prompt.txt'),
            buildCarouselAgentPrompt({
                request: requestPayload,
                directorPlan,
                hasCapsule: directorPlan.hasCapsule,
            }),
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

        // Fast Deterministic Route: try in-process host Chromium (~1.5s, $0 Docker boot) before falling back to Container #1
        if (directorPlan.executionRoute === 'fast_deterministic' && !session.usePanoramic && session.kind !== 'regenerate_slide') {
            await safeUpdateSession(prisma, session.id, {
                status: 'rendering_slides',
                progressPercent: 60,
                progressMessage: 'Fast-Path: Compiling & rendering slides in-process...',
            });
            const fastOk = await tryInProcessFastCarouselRender({
                workspaceDir,
                carouselDir,
                outDir,
                width,
                height,
                generatePdf: templateRow?.generatePdf !== false,
            });
            if (fastOk) {
                containerSuccess = true;
                usedFallbackRenderer = false;
                usedProvider = 'TRIMQA_FAST_RUNTIME';
            }
        }

        // Fast Deterministic Route skips external CLI loops; otherwise iterate connected CLIs with failover
        let candidate =
            containerSuccess || directorPlan.executionRoute === 'fast_deterministic'
                ? null
                : pickCarouselAccount(orderedAccounts, excludedIds);
        while (candidate) {
            await safeUpdateSession(prisma, session.id, {
                status: 'building',
                provider: candidate.provider,
                agentAccountId: candidate.id,
                progressPercent: 48,
                progressMessage: `Pass 3: Coding slides & inspecting visuals (${getProviderDisplayName(candidate.provider)})...`,
            });

            const nextBackup = pickCarouselAccount(orderedAccounts, new Set([...excludedIds, String(candidate.id)]));
            const res = await runContainerCarouselPass({
                session,
                account: candidate,
                workspaceDir,
                homeDir,
                outDir,
                width,
                height,
                generatePdf: templateRow?.generatePdf !== false,
                hasBackupCli: Boolean(nextBackup),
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

            const expectedPng =
                session.kind === 'regenerate_slide' && Number.isInteger(session.regenerateSlideIndex)
                    ? path.join(outDir, `slide-${String(Number(session.regenerateSlideIndex) + 1).padStart(2, '0')}.png`)
                    : path.join(outDir, 'slide-01.png');

            if (res.code === 0 && fs.existsSync(expectedPng)) {
                usedProvider = String(candidate.provider);
                if (fs.existsSync(path.join(outDir, 'fallback_used.flag'))) {
                    usedFallbackRenderer = true;
                }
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

        let qaReportPath = path.join(outDir, 'qa-report.json');
        let qaReport: any = fs.existsSync(qaReportPath)
            ? JSON.parse(await fs.promises.readFile(qaReportPath, 'utf8'))
            : { slideCount: 0, pdfGenerated: false, slides: [] };

        if (!containerSuccess) {
            usedFallbackRenderer = true;
            await safeUpdateSession(prisma, session.id, {
                status: 'rendering_slides',
                progressPercent: 68,
                progressMessage:
                    directorPlan.executionRoute === 'fast_deterministic'
                        ? 'Fast-Path: Rendering compiled Chromium deck & vector PDF...'
                        : 'Pass 4: Rendering & QA-verifying flagship Chromium deck...',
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
                generatePdf: templateRow?.generatePdf !== false,
            });
            const expectedPng =
                session.kind === 'regenerate_slide' && Number.isInteger(session.regenerateSlideIndex)
                    ? path.join(outDir, `slide-${String(Number(session.regenerateSlideIndex) + 1).padStart(2, '0')}.png`)
                    : path.join(outDir, 'slide-01.png');
            if (fallbackRes.code !== 0 || !fs.existsSync(expectedPng)) {
                throw new Error(`Carousel Chromium render failed (code ${fallbackRes.code}): ${fallbackRes.logs.slice(0, 300)}`);
            }
            qaReport = fs.existsSync(qaReportPath)
                ? JSON.parse(await fs.promises.readFile(qaReportPath, 'utf8'))
                : qaReport;
        }

        await safeUpdateSession(prisma, session.id, {
            status: 'uploading',
            progressPercent: 85,
            progressMessage: 'Uploading high-DPI PNG slides, Library assets & LinkedIn PDF...',
        });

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
                : session.kind === 'regenerate_slide' && session.parentSessionId
                ? `carousels/${session.userId}/${scopedProjectId || 'default'}/${session.parentSessionId}`
                : `carousels/${session.userId}/${scopedProjectId || 'default'}/${session.id}`;

        const slideUploads: Array<{ url: string; key: string; sizeBytes: number; fileName: string }> = [];
        for (const f of pngFiles) {
            const cacheBustSuffix = session.kind === 'regenerate_slide' ? `_${Date.now().toString(36)}` : '';
            const r2FileName = cacheBustSuffix ? f.replace(/\.png$/i, `${cacheBustSuffix}.png`) : f;
            const uploaded = await uploadArtifactToR2(path.join(outDir, f), `${keyPrefix}/${r2FileName}`, 'image/png');
            slideUploads.push({ ...uploaded, fileName: f });
        }

        let slideUrls = slideUploads.map((s) => s.url);
        if (session.kind === 'regenerate_slide' && Array.isArray(session.slideUrlsJson) && session.slideUrlsJson.length > 0) {
            const merged = session.slideUrlsJson.map(String);
            for (const up of slideUploads) {
                const m = up.fileName.match(/^slide-(\d+)\.png$/i);
                const idx = m ? Number(m[1]) - 1 : -1;
                if (idx >= 0 && idx < merged.length) {
                    merged[idx] = up.url;
                }
            }
            slideUrls = merged;
        }

        let pdfUrl: string | null = null;
        let pdfKey: string | null = null;
        let pdfSizeBytes = 0;
        const pdfPath = path.join(outDir, 'carousel.pdf');
        if (fs.existsSync(pdfPath)) {
            const up = await uploadArtifactToR2(pdfPath, `${keyPrefix}/carousel.pdf`, 'application/pdf');
            pdfUrl = up.url;
            pdfKey = up.key;
            pdfSizeBytes = up.sizeBytes;
        }

        let createdLibraryFolderId: string | null = session.libraryFolderId ? String(session.libraryFolderId) : null;
        const createdLibraryAssetIds: string[] = Array.isArray(session.libraryAssetIdsJson)
            ? session.libraryAssetIdsJson.map(String)
            : [];

        if (session.kind === 'build_template') {
            const linkedRefIds = Array.isArray(session.libraryAssetIdsJson)
                ? session.libraryAssetIdsJson.map(String).filter(Boolean)
                : [];
            const metaFromSpec =
                Array.isArray(session.slidesSpecJson) && session.slidesSpecJson[0]?._templateMeta
                    ? session.slidesSpecJson[0]._templateMeta
                    : {};
            const rebuildTplId = metaFromSpec?.rebuildTemplateId ? String(metaFromSpec.rebuildTemplateId) : '';
            if (metaFromSpec?.isDefault === true) {
                await prisma.carouselTemplate
                    ?.updateMany?.({
                        where: { userId: session.userId, projectId: scopedProjectId, isSystem: false },
                        data: { isDefault: false },
                    })
                    .catch(() => {});
            }
            const tplData: Record<string, any> = {
                name: String(metaFromSpec?.name || templateBundle?.name || session.topicOrPrompt || 'Custom Template').slice(0, 80),
                category: String(metaFromSpec?.category || templateBundle?.category || 'Custom'),
                archetypeKey: 'custom_html',
                renderTier: String(metaFromSpec?.renderTier || effectiveRenderTier || 'brand_custom'),
                description: String(templateBundle?.description || session.topicOrPrompt || '').slice(0, 600),
                colorGuidelines: String(metaFromSpec?.colorGuidelines || ''),
                aspectRatio: isSquare ? '1:1' : '4:5',
                slideCountDefault: slideUrls.length || effectiveSlideCount || 6,
                isDefault: Boolean(metaFromSpec?.isDefault),
                useBrandIdentity,
                defaultSkillIds: Array.isArray(metaFromSpec?.defaultSkillIds) ? metaFromSpec.defaultSkillIds.map(String) : [],
                linkedCharacterId: metaFromSpec?.linkedCharacterId ? String(metaFromSpec.linkedCharacterId) : null,
                useStockPhotos: session.useStockPhotos !== false,
                useCutouts: session.useCutouts !== false,
                usePanoramic: Boolean(session.usePanoramic),
                generatePdf: metaFromSpec?.generatePdf !== false,
                toolOverridesJson: metaFromSpec?.toolOverridesJson && typeof metaFromSpec.toolOverridesJson === 'object' ? metaFromSpec.toolOverridesJson : {},
                designTokensJson: templateBundle?.designTokensJson || {},
                htmlTemplate: templateBundle?.htmlTemplate || null,
                cssTemplate: templateBundle?.cssTemplate || slidesSpec?.globalCss || null,
                referenceImageUrlsJson: refUrls,
                referenceAssetIdsJson: linkedRefIds,
                sampleSlidesJson: Array.isArray(templateBundle?.sampleSlides)
                    ? templateBundle.sampleSlides
                    : slidesSpec?.slides || [],
                previewSlideUrlsJson: slideUrls,
                generatedByProvider: usedFallbackRenderer ? 'TRIMQA_ENGINE' : usedProvider,
            };
            let resolvedBuiltTplId = rebuildTplId;
            if (rebuildTplId && typeof prisma.carouselTemplate?.updateMany === 'function') {
                const upRes = await prisma.carouselTemplate
                    .updateMany({
                        where: { id: rebuildTplId, userId: session.userId, projectId: scopedProjectId, isSystem: false },
                        data: tplData,
                    })
                    .catch(() => ({ count: 0 }));
                if (Number(upRes?.count || 0) === 0) {
                    resolvedBuiltTplId = '';
                }
            } else {
                resolvedBuiltTplId = '';
            }
            if (!resolvedBuiltTplId) {
                const createdTpl = await prisma.carouselTemplate?.create?.({
                    data: {
                        userId: session.userId,
                        projectId: scopedProjectId,
                        isSystem: false,
                        ...tplData,
                    },
                });
                resolvedBuiltTplId = createdTpl?.id ? String(createdTpl.id) : '';
            }
            if (resolvedBuiltTplId) {
                await safeUpdateSession(prisma, session.id, { templateId: resolvedBuiltTplId });
            }
        } else {
            if (session.templateId && dbTemplateRow) {
                await prisma.carouselTemplate
                    ?.updateMany?.({
                        where: { id: String(session.templateId), userId: session.userId },
                        data: { useCount: { increment: 1 }, lastUsedAt: new Date() },
                    })
                    .catch(() => {});
            }

            // On regenerate_slide: update existing StudioMediaAsset entries + PDF + cover in place inside parent Library folder
            if (session.kind === 'regenerate_slide' && createdLibraryFolderId) {
                const baseId = String(session.parentSessionId || session.id).slice(0, 14);
                for (const s of slideUploads) {
                    const m = s.fileName.match(/^slide-(\d+)\.png$/i);
                    const slideNo = m ? m[1] : '01';
                    const existingAssetId = `car_${baseId}_s${slideNo}`;
                    await prisma.studioMediaAsset
                        ?.updateMany?.({
                            where: { id: existingAssetId, userId: session.userId, projectId: scopedProjectId },
                            data: {
                                r2Key: s.key,
                                r2Url: s.url,
                                fileSizeBytes: BigInt(s.sizeBytes || 0),
                                compressedSizeBytes: BigInt(s.sizeBytes || 0),
                            },
                        })
                        .catch(() => {});
                }
                if (pdfUrl && pdfKey) {
                    await prisma.studioMediaAsset
                        ?.updateMany?.({
                            where: { id: `car_${baseId}_pdf`, userId: session.userId, projectId: scopedProjectId },
                            data: {
                                r2Key: pdfKey,
                                r2Url: pdfUrl,
                                fileSizeBytes: BigInt(pdfSizeBytes || 0),
                                compressedSizeBytes: BigInt(pdfSizeBytes || 0),
                            },
                        })
                        .catch(() => {});
                }
                if (session.regenerateSlideIndex === 0 && slideUrls[0]) {
                    await prisma.studioMediaFolder
                        ?.updateMany?.({
                            where: { id: createdLibraryFolderId, userId: session.userId, projectId: scopedProjectId },
                            data: { coverImageUrl: slideUrls[0] },
                        })
                        .catch(() => {});
                }
            } else if (scopedProjectId && slideUploads.length > 0 && typeof prisma.studioMediaFolder?.create === 'function') {
                const folderId = `carfolder_${String(session.id).slice(0, 24)}`;
                const folderName = formatCarouselFolderName(new Date());
                try {
                    const folder = await prisma.studioMediaFolder.create({
                        data: {
                            id: folderId,
                            userId: session.userId,
                            projectId: scopedProjectId,
                            name: folderName,
                            kind: 'carousel',
                            isProtected: false,
                            coverImageUrl: slideUrls[0] || null,
                            colorValue: BigInt(0xFF0066FF),
                            deletedAt: null,
                        },
                    });
                    createdLibraryFolderId = String(folder?.id || folderId);

                    if (typeof prisma.studioMediaAsset?.create === 'function') {
                        for (let i = 0; i < slideUploads.length; i++) {
                            const s = slideUploads[i];
                            const assetId = `car_${String(session.id).slice(0, 14)}_s${String(i + 1).padStart(2, '0')}`;
                            await prisma.studioMediaAsset
                                .create({
                                    data: {
                                        id: assetId,
                                        userId: session.userId,
                                        projectId: scopedProjectId,
                                        folderId: createdLibraryFolderId,
                                        name: `Slide ${String(i + 1).padStart(2, '0')}.png`,
                                        type: 'image',
                                        mimeType: 'image/png',
                                        fileSizeBytes: BigInt(s.sizeBytes || 0),
                                        rawSizeBytes: BigInt(s.sizeBytes || 0),
                                        compressedSizeBytes: BigInt(s.sizeBytes || 0),
                                        r2Key: s.key,
                                        r2Url: s.url,
                                        compressionStatus: 'ready',
                                        tags: ['carousel', 'generated'],
                                        deletedAt: null,
                                    },
                                })
                                .catch(() => {});
                            createdLibraryAssetIds.push(assetId);
                        }

                        if (pdfUrl && pdfKey) {
                            const pdfAssetId = `car_${String(session.id).slice(0, 14)}_pdf`;
                            await prisma.studioMediaAsset
                                .create({
                                    data: {
                                        id: pdfAssetId,
                                        userId: session.userId,
                                        projectId: scopedProjectId,
                                        folderId: createdLibraryFolderId,
                                        name: 'Carousel Deck.pdf',
                                        type: 'document',
                                        mimeType: 'application/pdf',
                                        fileSizeBytes: BigInt(pdfSizeBytes || 0),
                                        rawSizeBytes: BigInt(pdfSizeBytes || 0),
                                        compressedSizeBytes: BigInt(pdfSizeBytes || 0),
                                        r2Key: pdfKey,
                                        r2Url: pdfUrl,
                                        compressionStatus: 'ready',
                                        tags: ['carousel', 'linkedin-pdf'],
                                        deletedAt: null,
                                    },
                                })
                                .catch(() => {});
                            createdLibraryAssetIds.push(pdfAssetId);
                        }
                    }
                } catch {
                    // Non-fatal: rendered session still succeeds even if Library folder row creation raced
                }
            }

            const linkedPosts: any[] = [];
            if (session.postId && prisma.socialPost?.findFirst) {
                const p = await prisma.socialPost.findFirst({
                    where: { id: String(session.postId), userId: session.userId, projectId: scopedProjectId },
                }).catch(() => null);
                if (p) linkedPosts.push(p);
            }
            if (linkedPosts.length === 0 && prisma.socialPost?.findMany && (session.parentSessionId || session.id)) {
                const targetSessId = String(session.parentSessionId || session.id);
                const matches = await prisma.socialPost.findMany({
                    where: {
                        userId: session.userId,
                        projectId: scopedProjectId,
                        metadata: { path: ['carouselSessionId'], equals: targetSessId },
                    },
                    take: 5,
                }).catch(() => []);
                for (const m of matches || []) linkedPosts.push(m);
            }
            for (const post of linkedPosts) {
                const prevMeta = (post.metadata && typeof post.metadata === 'object' ? post.metadata : {}) as Record<string, any>;
                await prisma.socialPost.updateMany({
                    where: { id: post.id, userId: session.userId, projectId: scopedProjectId },
                    data: {
                        mediaUrls: slideUrls,
                        thumbnailUrl: slideUrls[0] || post.thumbnailUrl,
                        metadata: {
                            ...prevMeta,
                            carouselSessionId: session.parentSessionId || session.id,
                            carouselPdfUrl: pdfUrl || prevMeta.carouselPdfUrl || null,
                            libraryFolderId: createdLibraryFolderId,
                            templateId: session.templateId || null,
                            archetypeKey,
                        },
                    },
                }).catch(() => {});
                await prisma.socialPostVariant
                    ?.updateMany?.({
                        where: { postId: post.id },
                        data: { customMediaUrls: slideUrls },
                    })
                    .catch(() => {});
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

        // Pack thin private (userId, projectId, templateId) Carousel Capsule -> R2 Vault + NVMe LRU + DB Index
        const persistTplId = activeTemplateId || (session.kind === 'build_template' ? String((await prisma.carouselRenderSession?.findUnique?.({ where: { id: session.id }, select: { templateId: true } }).catch(() => null))?.templateId || '') : '');
        if (persistTplId && typeof prisma.carouselTemplateCapsule?.upsert === 'function') {
            try {
                const memPath = path.join(carouselDir, 'TEMPLATE_MEMORY.md');
                const noteLines = [
                    `# Carousel Template Memory (${archetypeKey})`,
                    `- Aspect: ${isSquare ? '1:1' : '4:5'}, Slides: ${effectiveSlideCount}, Tier: ${effectiveRenderTier}`,
                    `- Typography/Contrast: ${repairedCount > 0 ? `Auto-tightened overflow on ${repairedCount} slide(s); keep copy <=38 words` : 'Passed clean WCAG AA DOM QA on first pass'}`,
                ];
                await fs.promises.writeFile(memPath, noteLines.join('\n') + '\n', 'utf8');
                await fs.promises.writeFile(
                    path.join(carouselDir, 'layout-slots.json'),
                    JSON.stringify(
                        {
                            archetypeKey,
                            format: isSquare ? '1:1' : '4:5',
                            slideCount: effectiveSlideCount,
                            renderTier: effectiveRenderTier,
                            designTokens: templateRow?.designTokensJson || {},
                        },
                        null,
                        2,
                    ),
                    'utf8',
                );
                if (slidesSpec?.globalCss) {
                    await fs.promises.writeFile(path.join(carouselDir, 'slides-theme.css'), String(slidesSpec.globalCss), 'utf8');
                }
                const reusableRels: string[] = [];
                for (const rel of ['carousel/TEMPLATE_MEMORY.md', 'carousel/slides-theme.css', 'carousel/layout-slots.json']) {
                    if (fs.existsSync(path.join(workspaceDir, rel))) reusableRels.push(rel);
                }
                // Persist reusable cutouts into carousel/cutouts/ for Warm Capsule runs
                const assetFiles = await fs.promises.readdir(assetsDir).catch(() => []);
                const cutoutFiles = assetFiles.filter((af) => /^cutout-\d+\.png$/i.test(af));
                if (cutoutFiles.length > 0) {
                    const capsuleCutoutDir = path.join(carouselDir, 'cutouts');
                    await fs.promises.mkdir(capsuleCutoutDir, { recursive: true });
                    for (const cf of cutoutFiles) {
                        await fs.promises.copyFile(path.join(assetsDir, cf), path.join(capsuleCutoutDir, cf)).catch(() => {});
                    }
                    reusableRels.push('carousel/cutouts');
                }
                if (reusableRels.length > 0) {
                    const capTarPath = path.join(outDir, 'carousel_capsule.tar.gz');
                    await new Promise<void>((resolve) => {
                        const pack = spawn('tar', ['--exclude=.env*', '--exclude=.git', '-czf', capTarPath, '-C', workspaceDir, ...reusableRels], { stdio: 'ignore' });
                        pack.on('close', () => resolve());
                        pack.on('error', () => resolve());
                    });
                    if (fs.existsSync(capTarPath)) {
                        const buf = await fs.promises.readFile(capTarPath);
                        if (buf.length > 32 && buf.length <= 15 * 1024 * 1024) {
                            const sha = crypto.createHash('sha256').update(buf).digest('hex');
                            const r2Key = buildExpectedCarouselCapsuleR2Key(session.userId, scopedProjectId, persistTplId);
                            const upCap = await uploadArtifactToR2(capTarPath, r2Key, 'application/gzip').catch(() => null);
                            if (upCap) {
                                const cacheDir = resolveDefaultCarouselCapsuleCacheDir();
                                const safeTpl = persistTplId.replace(/[^a-zA-Z0-9._-]/g, '_');
                                const scopedPid = (scopedProjectId || '_root').replace(/[^a-zA-Z0-9._-]/g, '_');
                                const cachedPath = path.join(cacheDir, session.userId, scopedPid, `car_${safeTpl}_${sha}.tar.gz`);
                                const tmpCachedPath = `${cachedPath}.tmp_${process.pid}_${Date.now()}`;
                                await fs.promises.mkdir(path.dirname(cachedPath), { recursive: true, mode: 0o700 }).catch(() => {});
                                await fs.promises.copyFile(capTarPath, tmpCachedPath).catch(() => {});
                                await fs.promises.rename(tmpCachedPath, cachedPath).catch(() => {});
                                pruneCapsuleCacheLru(cacheDir);

                                const summaryMd = noteLines.join('\n').slice(0, 1500);
                                await prisma.carouselTemplateCapsule.upsert({
                                    where: {
                                        userId_projectId_templateId: {
                                            userId: session.userId,
                                            projectId: scopedProjectId,
                                            templateId: persistTplId,
                                        },
                                    },
                                    create: {
                                        userId: session.userId,
                                        projectId: scopedProjectId,
                                        templateId: persistTplId,
                                        capsuleR2Key: upCap.key,
                                        capsuleSha256: sha,
                                        capsuleBytes: buf.length,
                                        renderCount: 1,
                                        learnedSummaryMd: summaryMd,
                                        reusableFiles: reusableRels,
                                        lastUsedAt: new Date(),
                                    },
                                    update: {
                                        capsuleR2Key: upCap.key,
                                        capsuleSha256: sha,
                                        capsuleBytes: buf.length,
                                        renderCount: { increment: 1 },
                                        learnedSummaryMd: summaryMd,
                                        reusableFiles: reusableRels,
                                        lastUsedAt: new Date(),
                                    },
                                }).catch(() => {});
                            }
                        }
                    }
                }
            } catch {
                // Non-fatal capsule sync
            }
        }

        await safeUpdateSession(prisma, session.id, {
            status: 'completed',
            progressPercent: 100,
            progressMessage: usedFallbackRenderer
                ? 'Carousel ready (saved to Library)'
                : `Carousel ready (${getProviderDisplayName(usedProvider)})`,
            stockAssetsJson: stockAssets.map(({ localFile: _l, containerPath: _c, ...rest }) => rest),
            slidesSpecJson: {
                globalCss: String(slidesSpec?.globalCss || parsedExistingCss || ''),
                slides: Array.isArray(slidesSpec?.slides)
                    ? slidesSpec.slides
                    : parsedExistingSlides,
            },
            slideUrlsJson: slideUrls,
            pdfUrl,
            pdfKey,
            qaReportJson: qaReport,
            failoverHistoryJson: failoverHistory,
            ...(createdLibraryFolderId ? { libraryFolderId: createdLibraryFolderId } : {}),
            ...(createdLibraryAssetIds.length > 0 ? { libraryAssetIdsJson: createdLibraryAssetIds } : {}),
            completedAt: new Date(),
            errorMessage: null,
        });
        await notifyCarouselBackend(session.id);
    } catch (err: any) {
        const msg = String(err?.message || 'Carousel generation failed.').slice(0, 600);
        await safeUpdateSession(prisma, session.id, {
            status: 'failed',
            progressMessage: 'Carousel failed',
            errorMessage: msg,
        });
        await notifyCarouselBackend(session.id);
    } finally {
        activeCarouselJobs = Math.max(0, activeCarouselJobs - 1);
        activeCarouselSessionIds.delete(String(session.id));
        await fs.promises.rm(baseDir, { recursive: true, force: true }).catch(() => {});
    }
}

export async function recoverOrphanedCarouselSessions(prisma: any): Promise<number> {
    if (!prisma?.carouselRenderSession?.updateMany) return 0;
    const excludeIds = Array.from(activeCarouselSessionIds);
    const res = await prisma.carouselRenderSession
        .updateMany({
            where: {
                status: { in: ['researching', 'sourcing_assets', 'building', 'rendering_slides', 'qa_checking', 'uploading'] },
                updatedAt: { lt: new Date(Date.now() - 5_000) },
                ...(excludeIds.length > 0 ? { id: { notIn: excludeIds } } : {}),
            },
            data: {
                status: 'queued',
                progressPercent: 5,
                progressMessage: 'Recovered after worker restart — resuming...',
            },
        })
        .catch(() => ({ count: 0 }));
    return Number(res?.count || 0);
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

            const pendingCount = Number(
                (await prisma.carouselRenderSession?.count?.({ where: { status: 'queued' } }).catch(() => 0)) || 0,
            );
            setFastLaneDemand(pendingCount > 0 || activeCarouselJobs > 0, 'carousel');
            while (activeCarouselJobs < MAX_CONCURRENT_CAROUSELS && hasHostContainerHeadroom('fast')) {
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

    wakeCarouselTickFn = () => {
        setImmediate(() => void tick());
    };
    void tick();
    return setInterval(() => void tick(), POLL_INTERVAL_MS);
}
