/**
 * Token-aware hierarchical context chunker & cross-day memory retriever for 180 Manager AI & AI Director.
 * Ensures long-running chats, cross-day questions ("5 days ago", "last month's best video"), and local
 * small-context models never lose key workspace facts or prior user conversations.
 */

export interface MemoryTurn {
    senderType: string;
    content: string;
    createdAt?: Date | string | null;
    conversationId?: string;
}

const STOP_WORDS = new Set([
    'the', 'a', 'an', 'and', 'or', 'to', 'of', 'in', 'on', 'for', 'with', 'is', 'was', 'are', 'were',
    'be', 'been', 'my', 'our', 'you', 'your', 'i', 'me', 'we', 'what', 'which', 'how', 'can', 'this',
    'that', 'about', 'from', 'have', 'has', 'had', 'did', 'do', 'does', 'it', 'please', 'tell',
]);

function tokenize(text: string): string[] {
    return String(text || '')
        .toLowerCase()
        .replace(/[^\p{L}\p{N}\s]/gu, ' ')
        .split(/\s+/)
        .filter((w) => w.length >= 3 && !STOP_WORDS.has(w));
}

function isoDay(raw: Date | string | null | undefined): string {
    if (!raw) return 'unknown-date';
    const d = raw instanceof Date ? raw : new Date(raw);
    return Number.isNaN(d.getTime()) ? 'unknown-date' : d.toISOString().slice(0, 10);
}

/**
 * Builds/updates a rolling structured digest (`ManagerConversation.summary`) from turns older than the active tail,
 * capping total summary length to ~1400 chars so every model tier fits comfortably.
 */
export function compactConversationSummary(turnsOlderThanRecent: MemoryTurn[], existingSummary?: string | null): string {
    const lines: string[] = [];
    if (existingSummary && existingSummary.trim()) {
        lines.push(...existingSummary.trim().split('\n').slice(-10));
    }
    for (const t of turnsOlderThanRecent) {
        const prefix = t.senderType === 'user' ? 'USER' : 'AI';
        const snippet = String(t.content || '').replace(/\s+/g, ' ').trim().slice(0, 180);
        if (!snippet) continue;
        const entry = `[${isoDay(t.createdAt)}] ${prefix}: ${snippet}`;
        if (!lines.includes(entry)) lines.push(entry);
    }
    const trimmed = lines.slice(-14).join('\n');
    return trimmed.length > 1400 ? trimmed.slice(trimmed.length - 1400) : trimmed;
}

/**
 * Chunks historical turns (both from older turns of the current thread AND previous threads from days ago),
 * scores each chunk against the query's semantic terms & recency, and packs top chunks within `maxChars`.
 */
export function retrieveRelevantMemoryChunks(
    allProjectTurns: MemoryTurn[],
    query: string,
    opts: { recentCount?: number; maxChars?: number } = {},
): string {
    const recentCount = opts.recentCount ?? 8;
    const maxChars = opts.maxChars ?? 2200;
    if (!allProjectTurns.length) return '';

    const olderTurns = allProjectTurns.length > recentCount ? allProjectTurns.slice(0, allProjectTurns.length - recentCount) : [];
    if (!olderTurns.length) return '';

    // Group adjacent turns into 2-message topical chunks WITHOUT crossing conversation boundaries.
    const chunks: Array<{ text: string; tokens: Set<string>; timestamp: number }> = [];
    for (let i = 0; i < olderTurns.length; ) {
        const first = olderTurns[i];
        const second = olderTurns[i + 1];
        const sameConv = Boolean(
            second && (!first.conversationId || !second.conversationId || first.conversationId === second.conversationId),
        );
        const pair = sameConv ? [first, second] : [first];
        i += pair.length;
        const day = isoDay(pair[0]?.createdAt);
        const body = pair
            .map((m) => `${m.senderType === 'user' ? 'USER' : 'AI'}: ${String(m.content || '').replace(/\s+/g, ' ').trim().slice(0, 320)}`)
            .join(' | ');
        const full = `[${day}] ${body}`;
        const ts = pair[pair.length - 1]?.createdAt ? new Date(pair[pair.length - 1]!.createdAt as any).getTime() : 0;
        chunks.push({ text: full, tokens: new Set(tokenize(full)), timestamp: Number.isFinite(ts) ? ts : 0 });
    }

    const qTokens = new Set(tokenize(query));
    const scored = chunks.map((c, idx) => {
        let overlap = 0;
        for (const t of qTokens) if (c.tokens.has(t)) overlap += 2;
        const recencyBonus = (idx + 1) / Math.max(1, chunks.length);
        return { ...c, score: overlap + recencyBonus };
    });

    scored.sort((a, b) => b.score - a.score);

    const chosen: string[] = [];
    let total = 0;
    for (const c of scored) {
        if (total + c.text.length + 1 > maxChars) continue;
        chosen.push(c.text);
        total += c.text.length + 1;
    }
    return chosen.join('\n');
}

export interface HistoricalPostMetric {
    id: string;
    title: string | null;
    content?: string | null;
    publishedAt?: Date | string | null;
    platform?: string | null;
    views: number;
    engagements: number;
}

/**
 * Extracts ranked top historical videos/posts across up to 90 days (e.g. "last month's best video"),
 * staying compact for both cloud and local models.
 */
export function summarizeHistoricalPerformance(posts: any[], limit = 12): HistoricalPostMetric[] {
    const out: HistoricalPostMetric[] = [];
    for (const p of posts || []) {
        let bestViews = 0;
        let bestEng = 0;
        let plat = p.socialAccount?.platform || null;
        for (const v of p.variants || []) {
            if (!plat && v.platform) plat = v.platform;
            const meta = v.platformMeta && typeof v.platformMeta === 'object' ? v.platformMeta : {};
            const m = meta.metrics && typeof meta.metrics === 'object' ? meta.metrics : {};
            const views = Number(m.views) || Number(m.reach) || 0;
            const eng = (Number(m.likes) || 0) + (Number(m.comments) || 0) + (Number(m.shares) || 0) + (Number(m.saves) || 0);
            if (views >= bestViews) {
                bestViews = views;
                bestEng = Math.max(bestEng, eng);
            }
        }
        out.push({
            id: p.id,
            title: p.title || (typeof p.content === 'string' ? p.content.slice(0, 70) : 'Untitled'),
            publishedAt: p.publishedAt || p.createdAt,
            platform: plat,
            views: bestViews,
            engagements: bestEng,
        });
    }
    out.sort((a, b) => b.views - a.views || b.engagements - a.engagements);
    return out.slice(0, limit);
}
