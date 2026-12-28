/**
 * Live industry & brand-identity news fetcher backed by TrendWorkerClient (/search).
 * Grounds Generate from Identity, Draft a Post, and Repurpose Ideas in timely real-world updates.
 */
import { createTrendWorkerClientFromEnv, type TrendWorkerClient, type WorkerSearchResult } from '@workspace/ai/research';

export interface IdentityNewsItem {
    title: string;
    url: string;
    snippet: string;
    publishedAt: string | null;
    source: string;
}

export interface IdentityNewsContext {
    queriesUsed: string[];
    newsItems: IdentityNewsItem[];
    promptBlock: string;
    researchedAt: string;
}

function asObj(v: unknown): Record<string, any> {
    return v && typeof v === 'object' && !Array.isArray(v) ? (v as Record<string, any>) : {};
}

function cleanTerm(v: unknown, maxLen = 60): string {
    return String(v ?? '')
        .replace(/[\r\n]+/g, ' ')
        .replace(/[^\p{L}\p{N}\s+&-]/gu, ' ')
        .replace(/\s+/g, ' ')
        .trim()
        .slice(0, maxLen);
}

/**
 * Builds crisp search queries from saved Brand Identity + optional custom topic + current month/year.
 */
export function buildIdentityNewsQueries(params: {
    project?: any;
    voice?: any;
    topic?: string;
    now?: Date;
}): string[] {
    const now = params.now || new Date();
    const monthYear = now.toLocaleDateString('en-US', { month: 'long', year: 'numeric' });
    const meta = asObj(params.voice?.metadata);
    const brand = asObj(meta.brand);

    const industry = cleanTerm(brand.industry, 50);
    const positioning = cleanTerm(brand.positioning, 60);
    const audience = cleanTerm(params.voice?.targetAudience || brand.targetAudience, 50);
    const pillars = Array.isArray(brand.contentPillars)
        ? brand.contentPillars.map((p: unknown) => cleanTerm(p, 32)).filter(Boolean)
        : [];
    const customTopic = cleanTerm(params.topic, 80);
    const desc = cleanTerm(params.project?.description, 60);
    const name = cleanTerm(params.project?.name, 40);

    const coreAnchor = industry || positioning || desc || audience || name || 'creator marketing';
    const queries: string[] = [];

    if (customTopic) {
        queries.push(`${customTopic} ${industry ? industry + ' ' : ''}latest news trends ${monthYear}`.trim());
        queries.push(`${customTopic} ${audience || coreAnchor} update`.trim());
    } else {
        queries.push(`${coreAnchor} latest news trends updates ${monthYear}`.trim());
        if (pillars.length) {
            queries.push(`${pillars[0]} ${industry || audience || ''} latest developments ${monthYear}`.trim());
        } else if (audience && audience !== coreAnchor) {
            queries.push(`${audience} trending topics news ${monthYear}`.trim());
        }
    }

    return Array.from(new Set(queries.filter((q) => q.length >= 4))).slice(0, 3);
}

export async function fetchLatestIdentityNews(
    params: {
        project?: any;
        voice?: any;
        topic?: string;
        days?: number;
        maxResults?: number;
        now?: Date;
    },
    workerOverride?: TrendWorkerClient | null,
): Promise<IdentityNewsContext> {
    const now = params.now || new Date();
    const queries = buildIdentityNewsQueries({
        project: params.project,
        voice: params.voice,
        topic: params.topic,
        now,
    });
    const worker = workerOverride !== undefined ? workerOverride : createTrendWorkerClientFromEnv();
    const empty: IdentityNewsContext = {
        queriesUsed: queries,
        newsItems: [],
        promptBlock: '',
        researchedAt: now.toISOString(),
    };
    if (!worker || !queries.length) return empty;

    try {
        const res = await worker.search({
            queries,
            days: params.days ?? 14,
            maxResults: params.maxResults ?? 6,
        });
        const seen = new Set<string>();
        const items: IdentityNewsItem[] = [];
        for (const r of (res?.results || []) as WorkerSearchResult[]) {
            const url = String(r?.url || '').trim();
            const title = String(r?.title || '').trim();
            if (!title || (url && seen.has(url))) continue;
            if (url) seen.add(url);
            items.push({
                title: title.slice(0, 180),
                url,
                snippet: String(r?.snippet || '').trim().slice(0, 320),
                publishedAt: r?.publishedAt || null,
                source: String(r?.source || r?.engine || 'web'),
            });
            if (items.length >= (params.maxResults ?? 6)) break;
        }
        const promptBlock = items.length
            ? items
                  .map((it, i) => `[News ${i + 1}] ${it.title}${it.publishedAt ? ` (${it.publishedAt})` : ''} — ${it.url}\n${it.snippet}`)
                  .join('\n\n')
            : '';
        return {
            queriesUsed: queries,
            newsItems: items,
            promptBlock,
            researchedAt: now.toISOString(),
        };
    } catch {
        return empty;
    }
}
