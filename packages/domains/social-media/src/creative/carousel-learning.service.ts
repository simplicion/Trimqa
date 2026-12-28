import { findFlagshipTemplate, FLAGSHIP_CAROUSEL_TEMPLATES } from './flagship-templates';

export interface CarouselEngagementMetrics {
    views?: number;
    likes?: number;
    comments?: number;
    shares?: number;
    saves?: number;
}

export type CarouselDiagnosis = 'strong' | 'weak_hook' | 'weak_cta' | 'balanced';

/**
 * Computes weighted engagement score prioritizing high-intent saves & shares:
 * Score = 3.0 * Saves + 2.5 * Shares + 2.0 * Comments + 0.5 * Likes
 */
export function computeWeightedEngagement(m: CarouselEngagementMetrics): number {
    const likes = Math.max(0, Number(m.likes || 0));
    const comments = Math.max(0, Number(m.comments || 0));
    const shares = Math.max(0, Number(m.shares || 0));
    const saves = Math.max(0, Number(m.saves || 0));
    const raw = 3.0 * saves + 2.5 * shares + 2.0 * comments + 0.5 * likes;
    return Number(raw.toFixed(2));
}

/** Applies exponential 30-day half-life decay so recent performance weighs stronger than stale runs. */
export function applyTimeDecay(score: number, ageDays: number, halfLifeDays = 30): number {
    if (score <= 0) return 0;
    const days = Math.max(0, Number.isFinite(ageDays) ? ageDays : 0);
    return Number((score * Math.exp((-Math.LN2 * days) / halfLifeDays)).toFixed(4));
}

/** Diagnoses whether a carousel underperformed on Slide 1 hook vs final CTA conversion. */
export function diagnoseCarouselOutcome(m: CarouselEngagementMetrics): CarouselDiagnosis {
    const views = Math.max(0, Number(m.views || 0));
    const likes = Math.max(0, Number(m.likes || 0));
    const comments = Math.max(0, Number(m.comments || 0));
    const shares = Math.max(0, Number(m.shares || 0));
    const saves = Math.max(0, Number(m.saves || 0));

    if (views > 0 && views < 150 && saves + shares <= 2) {
        return 'weak_hook';
    }
    const saveShareTotal = saves + shares;
    if ((views >= 500 || likes >= 30) && saveShareTotal <= 2 && comments <= 1) {
        return 'weak_cta';
    }
    const engagementPer1k = views > 0 ? ((saveShareTotal * 3 + comments * 2 + likes * 0.5) / views) * 1000 : saveShareTotal;
    if (engagementPer1k >= 35 || saveShareTotal >= 12) {
        return 'strong';
    }
    return 'balanced';
}

export interface ArchetypeScoreSummary {
    archetypeKey: string;
    sampleCount: number;
    decayedAvgScore: number;
    lastDiagnosis: CarouselDiagnosis | null;
}

export function summarizeArchetypeScores(
    records: Array<{
        archetypeKey: string;
        weightedScore: number;
        diagnosis?: string | null;
        publishedAt?: Date | string;
    }>,
    now: Date = new Date()
): Map<string, ArchetypeScoreSummary> {
    const acc = new Map<string, { weightSum: number; scoreSum: number; count: number; lastDiagnosis: CarouselDiagnosis | null; latestMs: number }>();

    for (const r of records || []) {
        const key = String(r.archetypeKey || '').trim();
        if (!key) continue;
        const pubMs = r.publishedAt ? new Date(r.publishedAt).getTime() : now.getTime();
        const ageDays = Math.max(0, (now.getTime() - (Number.isFinite(pubMs) ? pubMs : now.getTime())) / 86_400_000);
        const decayWeight = Math.max(0.05, Math.exp((-Math.LN2 * ageDays) / 30));
        const cur = acc.get(key) || { weightSum: 0, scoreSum: 0, count: 0, lastDiagnosis: null, latestMs: 0 };
        cur.weightSum += decayWeight;
        cur.scoreSum += Number(r.weightedScore || 0) * decayWeight;
        cur.count += 1;
        if (pubMs >= cur.latestMs) {
            cur.latestMs = pubMs;
            cur.lastDiagnosis = (r.diagnosis as CarouselDiagnosis) || null;
        }
        acc.set(key, cur);
    }

    const out = new Map<string, ArchetypeScoreSummary>();
    for (const [k, v] of acc.entries()) {
        out.set(k, {
            archetypeKey: k,
            sampleCount: v.count,
            decayedAvgScore: Number((v.scoreSum / Math.max(0.001, v.weightSum)).toFixed(2)),
            lastDiagnosis: v.lastDiagnosis,
        });
    }
    return out;
}

/**
 * 80% Exploit / 20% Explore bandit selector strictly within one (userId, projectId).
 * Respects creator Favorite signals as a slight tie-breaking prior while rotating under-tested archetypes.
 */
export function selectArchetypeBandit(params: {
    records: Array<{ archetypeKey: string; weightedScore: number; diagnosis?: string | null; publishedAt?: Date | string }>;
    candidateArchetypes?: string[];
    favoriteArchetypes?: Set<string>;
    rand?: number;
    now?: Date;
}): { archetypeKey: string; reason: 'exploit' | 'explore' | 'favorite_prior' } {
    const candidates =
        params.candidateArchetypes && params.candidateArchetypes.length > 0
            ? params.candidateArchetypes
            : FLAGSHIP_CAROUSEL_TEMPLATES.map((t) => t.archetypeKey);
    const favs = params.favoriteArchetypes || new Set<string>();
    const scores = summarizeArchetypeScores(params.records, params.now || new Date());
    const roll = typeof params.rand === 'number' ? params.rand : Math.random();

    if (params.records.length === 0) {
        for (const c of candidates) {
            if (favs.has(c)) return { archetypeKey: c, reason: 'favorite_prior' };
        }
        return { archetypeKey: candidates[0] || 'business_colorblock_cutout', reason: 'explore' };
    }

    if (roll >= 0.8) {
        // Explore least-tested archetype
        const sortedByCount = [...candidates].sort((a, b) => {
            const ca = scores.get(a)?.sampleCount || 0;
            const cb = scores.get(b)?.sampleCount || 0;
            return ca - cb;
        });
        return { archetypeKey: sortedByCount[0], reason: 'explore' };
    }

    const sortedByScore = [...candidates].sort((a, b) => {
        const sa = (scores.get(a)?.decayedAvgScore || 0) + (favs.has(a) ? 4 : 0);
        const sb = (scores.get(b)?.decayedAvgScore || 0) + (favs.has(b) ? 4 : 0);
        return sb - sa;
    });
    return { archetypeKey: sortedByScore[0], reason: 'exploit' };
}

export class CarouselLearningService {
    static async recordOutcome(
        db: any,
        input: {
            userId: string;
            projectId: string;
            postId?: string | null;
            templateId?: string | null;
            archetypeKey?: string | null;
            hookArchetype?: string | null;
            ctaType?: string | null;
            slideCount?: number;
            metrics: CarouselEngagementMetrics;
            publishedAt?: Date;
        }
    ) {
        const userId = String(input.userId || '').trim();
        const projectId = String(input.projectId || '').trim();
        if (!userId || !projectId) throw new Error('userId and projectId are required');

        const archetypeKey =
            String(input.archetypeKey || '').trim() ||
            findFlagshipTemplate(String(input.templateId || ''))?.archetypeKey ||
            'editorial_bold';

        const weightedScore = computeWeightedEngagement(input.metrics);
        const diagnosis = diagnoseCarouselOutcome(input.metrics);

        const row = await db.carouselPerformanceRecord?.create?.({
            data: {
                userId,
                projectId,
                postId: input.postId || null,
                templateId: input.templateId || null,
                archetypeKey,
                hookArchetype: input.hookArchetype || null,
                ctaType: input.ctaType || null,
                slideCount: Math.max(2, Number(input.slideCount || 6)),
                views: Math.max(0, Math.round(Number(input.metrics.views || 0))),
                likes: Math.max(0, Math.round(Number(input.metrics.likes || 0))),
                comments: Math.max(0, Math.round(Number(input.metrics.comments || 0))),
                shares: Math.max(0, Math.round(Number(input.metrics.shares || 0))),
                saves: Math.max(0, Math.round(Number(input.metrics.saves || 0))),
                weightedScore,
                diagnosis,
                publishedAt: input.publishedAt || new Date(),
            },
        });

        if (input.templateId && db.carouselTemplate?.updateMany) {
            const tplRows = await db.carouselPerformanceRecord
                ?.findMany?.({
                    where: { userId, projectId, templateId: String(input.templateId) },
                    orderBy: { publishedAt: 'desc' },
                    take: 50,
                })
                .catch(() => []);
            if (Array.isArray(tplRows) && tplRows.length > 0) {
                const summary = summarizeArchetypeScores(tplRows).get(archetypeKey);
                if (summary) {
                    await db.carouselTemplate
                        .updateMany({
                            where: { id: String(input.templateId), userId, projectId },
                            data: { avgPerformanceScore: summary.decayedAvgScore },
                        })
                        .catch(() => {});
                }
            }
        }

        let promoted = false;
        if (diagnosis === 'strong' && db.carouselPerformanceRecord?.findMany) {
            const recentSame = await db.carouselPerformanceRecord
                .findMany({
                    where: { userId, projectId, archetypeKey },
                    orderBy: { publishedAt: 'desc' },
                    take: 3,
                })
                .catch(() => []);
            if (Array.isArray(recentSame) && recentSame.length >= 3 && recentSame.every((r: any) => r?.diagnosis === 'strong')) {
                promoted = true;
            }
        }

        if (db.agentMemory?.create && (diagnosis === 'strong' || diagnosis === 'weak_hook' || diagnosis === 'weak_cta')) {
            const lessonText = promoted
                ? `PROVEN WINNER (3 consecutive hits): Carousel style "${archetypeKey}" consistently drives top saves/shares (${weightedScore} pts) in this project.`
                : diagnosis === 'strong'
                ? `Carousel style "${archetypeKey}" drove strong saves/shares (${weightedScore} pts) in this project.`
                : diagnosis === 'weak_hook'
                ? `Slide 1 hooks for "${archetypeKey}" saw low views; sharpen curiosity/contrast on next run.`
                : `Final CTA for "${archetypeKey}" earned impressions but low saves/comments; use a single stronger save/comment CTA.`;

            await db.agentMemory
                .create({
                    data: {
                        userId,
                        projectId,
                        kind: 'performance',
                        scope: 'creative',
                        key: promoted ? `carousel:winner:${archetypeKey}` : `carousel:outcome:${archetypeKey}`,
                        text: lessonText,
                        payload: { archetypeKey, weightedScore, diagnosis, promoted, metrics: input.metrics },
                        weight: promoted ? 2.0 : diagnosis === 'strong' ? 1.5 : 1.0,
                    },
                })
                .catch(() => {});
        }

        return { record: row, weightedScore, diagnosis, promoted };
    }

    static async recordEditorFeedback(
        db: any,
        input: {
            userId: string;
            projectId: string;
            accepted: boolean;
            templateId?: string | null;
            archetypeKey?: string | null;
            note?: string | null;
        }
    ) {
        const userId = String(input.userId || '').trim();
        const projectId = String(input.projectId || '').trim();
        if (!userId || !projectId) throw new Error('userId and projectId are required');
        const archetypeKey = String(input.archetypeKey || findFlagshipTemplate(String(input.templateId || ''))?.archetypeKey || 'editorial_bold');
        const cleanNote = String(input.note || '').trim().slice(0, 300);

        const row = await db.agentMemory?.create?.({
            data: {
                userId,
                projectId,
                kind: input.accepted ? 'proposal_accepted' : 'proposal_rejected',
                scope: 'creative',
                key: `carousel:feedback:${archetypeKey}`,
                text: cleanNote || (input.accepted ? `Accepted carousel style ${archetypeKey}` : `Requested revision for ${archetypeKey}`),
                payload: { templateId: input.templateId || null, archetypeKey, note: cleanNote || null },
                weight: input.accepted ? 1.35 : 1.0,
            },
        });
        return { feedback: row };
    }

    static async getProjectRecommendations(db: any, userId: string, projectId: string) {
        const [records, sysFavMem] = await Promise.all([
            db.carouselPerformanceRecord
                ?.findMany?.({
                    where: { userId, projectId },
                    orderBy: { publishedAt: 'desc' },
                    take: 100,
                })
                .catch(() => []),
            db.agentMemory
                ?.findMany?.({
                    where: { userId, projectId, kind: 'preference', scope: 'creative', key: { startsWith: 'carousel:fav:' } },
                })
                .catch(() => []),
        ]);
        const favKeys = new Set<string>(
            (sysFavMem || [])
                .filter((m: any) => m?.payload?.favorite === true)
                .map((m: any) => String(m.key || '').replace('carousel:fav:', ''))
                .filter(Boolean)
        );
        const scores = summarizeArchetypeScores(records || []);
        const bestPick = selectArchetypeBandit({ records: records || [], favoriteArchetypes: favKeys });
        return { scores, favoriteSystemKeys: favKeys, bestPick };
    }
}
