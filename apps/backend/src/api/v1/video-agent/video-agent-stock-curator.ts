import { BgmSearchTool, PexelsClient, PixabayClient, searchFreeMedia } from '@workspace/video-engine-runtime';

export interface CuratedImageCandidate {
    id: string;
    provider: string;
    title: string;
    url: string;
    thumbnailUrl: string | null;
    width?: number;
    height?: number;
    license: string;
    attribution: string;
    creditRequired: boolean;
    query: string;
}

export interface CuratedAudioCandidate {
    id: string;
    kind: 'music' | 'sfx';
    provider: string;
    title: string;
    url: string;
    durationSec?: number;
    license: string;
    attribution: string;
    creditRequired: boolean;
    query: string;
}

export interface CuratedStockAssetPlan {
    enabledChannels: {
        images: boolean;
        music: boolean;
        sfx: boolean;
        videoEffects: boolean;
    };
    aiDecisionSummary: string;
    images: CuratedImageCandidate[];
    music: CuratedAudioCandidate[];
    sfx: CuratedAudioCandidate[];
    proceduralSfxPresets: string[];
}

interface QueryPlan {
    shouldUseImages: boolean;
    reason: string;
    imageQueries: string[];
    musicQuery: string;
    sfxKeywords: string[];
}

function heuristicQueryPlan(prompt: string): QueryPlan {
    const cleaned = String(prompt || '')
        .replace(/[^\w\s-]/g, ' ')
        .trim()
        .split(/\s+/)
        .filter((w) => w.length > 3 && !/^(this|that|with|from|your|make|create|video|script|animated|please)$/i.test(w));

    const topic = cleaned.slice(0, 4).join(' ') || 'business creator';
    const isMinimal = /\b(text only|minimalist flat|no photos|abstract diagram)\b/i.test(prompt);

    let musicQuery = 'upbeat modern electronic tech';
    if (/\b(calm|relax|health|medical|study|documentary)\b/i.test(prompt)) {
        musicQuery = 'ambient calm warm';
    } else if (/\b(cinematic|dramatic|finance|alert|warning|news)\b/i.test(prompt)) {
        musicQuery = 'cinematic dramatic pulse';
    } else if (/\b(lofi|chill|vlog)\b/i.test(prompt)) {
        musicQuery = 'lofi study chill';
    }

    return {
        shouldUseImages: !isMinimal,
        reason: isMinimal
            ? 'Prompt requests clean abstract typography without photo clutter.'
            : `Curated stock visuals & audio for "${topic}".`,
        imageQueries: [topic, cleaned.slice(1, 5).join(' ')].filter(Boolean).slice(0, 2),
        musicQuery,
        sfxKeywords: ['whoosh', 'click pop', 'notification chime'],
    };
}

async function planStockQueriesWithAi(params: {
    prompt: string;
    wantImages: boolean;
    wantMusic: boolean;
    wantSfx: boolean;
}): Promise<QueryPlan> {
    const fallback = heuristicQueryPlan(params.prompt);
    const openaiKey = (process.env.OPENAI_API_KEY || '').trim();
    if (!openaiKey) return fallback;

    try {
        const res = await fetch('https://api.openai.com/v1/chat/completions', {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json',
                Authorization: `Bearer ${openaiKey}`,
            },
            body: JSON.stringify({
                model: 'gpt-4o-mini',
                temperature: 0.2,
                response_format: { type: 'json_object' },
                messages: [
                    {
                        role: 'system',
                        content:
                            'You are Trimqa Stock & Audio Curator Agent. Analyze the user video prompt and output JSON: ' +
                            '{ "shouldUseImages": boolean, "reason": string, "imageQueries": string[] (max 3 short English stock search phrases if real photos/vectors genuinely elevate the scenes, else []), ' +
                            '"musicQuery": string (mood/tempo phrase e.g. "upbeat modern tech" or "calm acoustic"), ' +
                            '"sfxKeywords": string[] (max 3 short sound keywords e.g. ["whoosh", "pop click", "notification"]) }.',
                    },
                    {
                        role: 'user',
                        content: `Requested toggles: images=${params.wantImages}, music=${params.wantMusic}, sfx=${params.wantSfx}\nVideo prompt/script:\n${params.prompt.slice(0, 2000)}`,
                    },
                ],
            }),
            signal: AbortSignal.timeout(6_000),
        });
        if (!res.ok) return fallback;
        const data: any = await res.json();
        const parsed = JSON.parse(String(data?.choices?.[0]?.message?.content || '{}'));
        return {
            shouldUseImages: params.wantImages && parsed.shouldUseImages !== false,
            reason: typeof parsed.reason === 'string' && parsed.reason.trim() ? parsed.reason.trim() : fallback.reason,
            imageQueries: Array.isArray(parsed.imageQueries)
                ? parsed.imageQueries.map((s: unknown) => String(s || '').trim()).filter(Boolean).slice(0, 3)
                : fallback.imageQueries,
            musicQuery:
                typeof parsed.musicQuery === 'string' && parsed.musicQuery.trim()
                    ? parsed.musicQuery.trim()
                    : fallback.musicQuery,
            sfxKeywords: Array.isArray(parsed.sfxKeywords)
                ? parsed.sfxKeywords.map((s: unknown) => String(s || '').trim()).filter(Boolean).slice(0, 3)
                : fallback.sfxKeywords,
        };
    } catch {
        return fallback;
    }
}

export async function curateMediaForRenderJob(params: {
    prompt: string;
    aspectRatio?: string;
    durationSec?: number;
    useStockImages?: boolean;
    useBackgroundMusic?: boolean;
    useSoundEffects?: boolean;
    useVideoEffects?: boolean;
}): Promise<CuratedStockAssetPlan | null> {
    const wantImages = params.useStockImages === true;
    const wantMusic = params.useBackgroundMusic === true;
    const wantSfx = params.useSoundEffects === true;
    const wantVfx = params.useVideoEffects === true;

    if (!wantImages && !wantMusic && !wantSfx && !wantVfx) {
        return null;
    }

    const plan = await planStockQueriesWithAi({
        prompt: params.prompt,
        wantImages,
        wantMusic,
        wantSfx,
    });

    const aspect = String(params.aspectRatio || '9:16');
    const orientation = aspect === '9:16' ? 'portrait' : aspect === '1:1' ? 'square' : 'landscape';

    const images: CuratedImageCandidate[] = [];
    const music: CuratedAudioCandidate[] = [];
    const sfx: CuratedAudioCandidate[] = [];

    const tasks: Array<Promise<void>> = [];

    if (wantImages && plan.shouldUseImages && plan.imageQueries.length > 0) {
        for (const q of plan.imageQueries.slice(0, 2)) {
            tasks.push(
                (async () => {
                    const seenUrls = new Set<string>();
                    const results = await Promise.allSettled([
                        PixabayClient.searchImages({
                            query: q,
                            orientation: orientation === 'portrait' ? 'vertical' : 'horizontal',
                            perPage: 4,
                        }),
                        PexelsClient.searchStock({
                            query: q,
                            type: 'photo',
                            orientation,
                            perPage: 4,
                        }),
                        searchFreeMedia({
                            query: q,
                            kind: 'image',
                            orientation,
                            limit: 3,
                            timeoutMs: 4500,
                        }),
                    ]);

                    const pixRes = results[0].status === 'fulfilled' ? (results[0].value as any) : null;
                    for (const img of pixRes?.images || []) {
                        const url = String(img?.downloadUrl || img?.largeImageURL || '');
                        if (!url.startsWith('https://') || seenUrls.has(url)) continue;
                        seenUrls.add(url);
                        images.push({
                            id: `pixabay_${img.id || seenUrls.size}`,
                            provider: 'pixabay',
                            title: String(img.tags || q),
                            url,
                            thumbnailUrl: String(img.previewURL || url),
                            width: Number(img.imageWidth || 0) || undefined,
                            height: Number(img.imageHeight || 0) || undefined,
                            license: 'Pixabay Content License',
                            attribution: `Image by ${img.user || 'Pixabay contributor'} on Pixabay`,
                            creditRequired: false,
                            query: q,
                        });
                        if (images.length >= 6) return;
                    }

                    const pexRes = results[1].status === 'fulfilled' ? (results[1].value as any) : null;
                    for (const photo of pexRes?.photos || []) {
                        const url = String(photo?.downloadUrl || photo?.url || '');
                        if (!url.startsWith('https://') || seenUrls.has(url)) continue;
                        seenUrls.add(url);
                        images.push({
                            id: `pexels_${photo.id || seenUrls.size}`,
                            provider: 'pexels',
                            title: String(photo.alt || q),
                            url,
                            thumbnailUrl: String(photo.thumbnailUrl || url),
                            width: Number(photo.width || 0) || undefined,
                            height: Number(photo.height || 0) || undefined,
                            license: 'Pexels License',
                            attribution: `Photo by ${photo.photographer || 'Pexels creator'} on Pexels`,
                            creditRequired: false,
                            query: q,
                        });
                        if (images.length >= 6) return;
                    }

                    const freeRes = results[2].status === 'fulfilled' ? (results[2].value as any) : null;
                    for (const item of freeRes?.items || []) {
                        const url = String(item?.url || '');
                        if (!url.startsWith('https://') || seenUrls.has(url)) continue;
                        seenUrls.add(url);
                        images.push({
                            id: String(item.id || `free_${seenUrls.size}`),
                            provider: String(item.provider || 'openverse'),
                            title: String(item.title || q),
                            url,
                            thumbnailUrl: item.previewUrl || null,
                            width: item.width,
                            height: item.height,
                            license: String(item.license || 'CC0-1.0'),
                            attribution: String(item.attribution || 'Open-source stock image'),
                            creditRequired: Boolean(item.creditRequired),
                            query: q,
                        });
                        if (images.length >= 6) return;
                    }
                })()
            );
        }
    }

    if (wantMusic) {
        tasks.push(
            (async () => {
                try {
                    const bgm = await BgmSearchTool.searchTracks({
                        query: plan.musicQuery,
                        limit: 3,
                        minDurationSec: Math.min(Math.max(Number(params.durationSec || 45), 20), 120),
                    });
                    for (const t of (bgm?.tracks || []).slice(0, 2)) {
                        if (!t?.url?.startsWith('https://')) continue;
                        music.push({
                            id: `bgm_${music.length + 1}`,
                            kind: 'music',
                            provider: String(t.provider || 'catalog'),
                            title: String(t.title || plan.musicQuery),
                            url: t.url,
                            durationSec: Number(t.durationSec || 0) || undefined,
                            license: String(t.license || 'CC-BY-4.0'),
                            attribution: String(t.attribution || t.artist || 'Royalty-Free Music'),
                            creditRequired: /by/i.test(String(t.license || '')),
                            query: plan.musicQuery,
                        });
                    }
                } catch {
                    // Non-fatal
                }
            })()
        );
    }

    if (wantSfx) {
        tasks.push(
            (async () => {
                try {
                    const freeSfx = await searchFreeMedia({
                        query: plan.sfxKeywords[0] || 'whoosh',
                        kind: 'sfx',
                        maxDurationSec: 4,
                        limit: 4,
                        timeoutMs: 4500,
                    });
                    for (const item of (freeSfx?.items || []).slice(0, 4)) {
                        if (!item?.url?.startsWith('https://')) continue;
                        sfx.push({
                            id: String(item.id || `sfx_${sfx.length + 1}`),
                            kind: 'sfx',
                            provider: String(item.provider || 'openverse'),
                            title: String(item.title || 'Transition SFX'),
                            url: item.url,
                            durationSec: item.durationSec,
                            license: String(item.license || 'CC0-1.0'),
                            attribution: String(item.attribution || 'Royalty-Free SFX'),
                            creditRequired: Boolean(item.creditRequired),
                            query: plan.sfxKeywords[0] || 'whoosh',
                        });
                    }
                } catch {
                    // Deterministic /usr/local/bin/sfx-synth still always works offline
                }
            })()
        );
    }

    await Promise.allSettled(tasks);

    return {
        enabledChannels: {
            images: wantImages,
            music: wantMusic,
            sfx: wantSfx,
            videoEffects: wantVfx,
        },
        aiDecisionSummary: plan.reason,
        images: images.slice(0, 6),
        music: music.slice(0, 2),
        sfx: sfx.slice(0, 4),
        proceduralSfxPresets: wantSfx || wantVfx ? ['whoosh', 'click', 'chime', 'riser', 'boom'] : [],
    };
}
