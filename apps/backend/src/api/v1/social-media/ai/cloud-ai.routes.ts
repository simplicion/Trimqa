import crypto from 'node:crypto';
import { Router, Request, Response } from 'express';
import {
    AICompanyConfigService,
    aiProviderService,
    buildLanguageDirective,
    designCarouselFromPrompt,
    estimateCallCostUsd,
    getProjectContentLanguages,
    transformContentWithAI,
    ModelPurpose,
} from '@workspace/ai';
import { getSharedCacheAdapter, prisma } from '@workspace/db';
import {
    CarouselDesignRequestSchema,
    ContentLanguageSpecSchema,
    ContentTransformRequestSchema,
} from '@workspace/video-contracts';
import { redis } from '../../../../config/redis';
import { SocialBillingService } from '../billing/social-billing.service';
import { resolveHttpProjectScope, sendRouteError } from '../route-errors';

export type CloudAiTask = 'reply' | 'script' | 'trend' | 'ideas' | 'director2d' | 'copilot' | 'general';

interface TaskPolicy {
    purpose: ModelPurpose;
    providerOrder: string[];
    maxOutputTokens: number;
    cacheTtlSec: number;
}

const TASK_POLICIES: Record<CloudAiTask, TaskPolicy> = {
    reply: { purpose: 'general', providerOrder: ['gemini', 'openai', 'groq', 'claude'], maxOutputTokens: 600, cacheTtlSec: 0 },
    general: { purpose: 'general', providerOrder: ['gemini', 'openai', 'groq', 'claude'], maxOutputTokens: 1600, cacheTtlSec: 0 },
    copilot: { purpose: 'general', providerOrder: ['gemini', 'openai', 'groq', 'claude'], maxOutputTokens: 1800, cacheTtlSec: 0 },
    ideas: { purpose: 'general', providerOrder: ['gemini', 'openai', 'groq', 'claude'], maxOutputTokens: 1800, cacheTtlSec: 6 * 3600 },
    trend: { purpose: 'general', providerOrder: ['gemini', 'openai', 'groq', 'claude'], maxOutputTokens: 2400, cacheTtlSec: 6 * 3600 },
    script: { purpose: 'general', providerOrder: ['gemini', 'openai', 'groq', 'claude'], maxOutputTokens: 4096, cacheTtlSec: 0 },
    director2d: { purpose: 'director', providerOrder: ['gemini', 'openai', 'claude', 'groq'], maxOutputTokens: 6144, cacheTtlSec: 0 },
};

const MAX_SYSTEM_CHARS = 18_000;
const MAX_USER_CHARS = 48_000;
const RATE_LIMIT_WINDOW_SEC = 60;
const RATE_LIMIT_MAX_REQ = Math.max(5, Number(process.env.AI_RATE_LIMIT_PER_MIN || 20));
const PAID_MONTHLY_CAP_USD = Math.max(0.25, Number(process.env.AI_USER_MONTHLY_CAP_USD || 2.0));
const TRIAL_CAP_USD = Math.max(0.05, Number(process.env.AI_TRIAL_CAP_USD || 0.15));

// Lightweight in-memory fallback when Redis is absent (tests / local dev).
const memStore = new Map<string, { value: string; expiresAt: number }>();

async function storeGet(key: string): Promise<string | null> {
    if (redis && redis.status === 'ready') {
        try {
            return await redis.get(key);
        } catch {}
    }
    const adapter = getSharedCacheAdapter();
    if (adapter) {
        try {
            return await adapter.get(key);
        } catch {}
    }
    const entry = memStore.get(key);
    if (!entry) return null;
    if (entry.expiresAt > 0 && entry.expiresAt < Date.now()) {
        memStore.delete(key);
        return null;
    }
    return entry.value;
}

async function storeSet(key: string, value: string, ttlSec: number): Promise<void> {
    if (redis && redis.status === 'ready') {
        try {
            await redis.set(key, value, 'EX', ttlSec);
            return;
        } catch {}
    }
    const adapter = getSharedCacheAdapter();
    if (adapter) {
        try {
            await adapter.setEx(key, value, ttlSec);
            return;
        } catch {}
    }
    memStore.set(key, { value, expiresAt: Date.now() + ttlSec * 1000 });
}

async function storeIncrWithTtl(key: string, ttlSec: number): Promise<number> {
    if (redis && redis.status === 'ready') {
        try {
            const count = await redis.incr(key);
            if (count === 1) await redis.expire(key, ttlSec);
            return count;
        } catch {}
    }
    const adapter = getSharedCacheAdapter();
    if (adapter) {
        try {
            return await adapter.incrEx(key, ttlSec);
        } catch {}
    }
    const now = Date.now();
    const cur = memStore.get(key);
    if (!cur || cur.expiresAt < now) {
        memStore.set(key, { value: '1', expiresAt: now + ttlSec * 1000 });
        return 1;
    }
    const next = (Number(cur.value) || 0) + 1;
    memStore.set(key, { value: String(next), expiresAt: cur.expiresAt });
    return next;
}

async function storeIncrFloatWithTtl(key: string, delta: number, ttlSec: number): Promise<number> {
    if (redis && redis.status === 'ready') {
        try {
            const next = await redis.incrbyfloat(key, delta);
            await redis.expire(key, ttlSec);
            return Number(next);
        } catch {}
    }
    const cur = Number((await storeGet(key)) || '0');
    const next = cur + delta;
    await storeSet(key, String(next), ttlSec);
    return next;
}

function approxTokens(text: string): number {
    return Math.ceil((text || '').length / 4);
}

function monthBucket(): string {
    const d = new Date();
    return `${d.getUTCFullYear()}-${String(d.getUTCMonth() + 1).padStart(2, '0')}`;
}

export interface CloudAiRouterDeps {
    getSettings?: (userId?: string, purpose?: ModelPurpose) => Promise<any>;
    generate?: typeof aiProviderService.generateWithFailover;
    checkBilling?: typeof SocialBillingService.checkAccess;
    cacheGet?: (key: string) => Promise<string | null>;
    cacheSet?: (key: string, val: string, ttlSec: number) => Promise<void>;
    incrRate?: (key: string, ttlSec: number) => Promise<number>;
    incrSpend?: (key: string, delta: number, ttlSec: number) => Promise<number>;
    getSpend?: (key: string) => Promise<number>;
}

export function createCloudAiRouter(deps: CloudAiRouterDeps = {}): Router {
    const router = Router();
    const getSettings = deps.getSettings ?? ((userId, purpose) =>
        AICompanyConfigService.getCompanyAISettings(userId, { purpose }).then((r) => r.settings));
    const runGenerate = deps.generate ?? aiProviderService.generateWithFailover.bind(aiProviderService);
    const checkBilling = deps.checkBilling ?? SocialBillingService.checkAccess.bind(SocialBillingService);
    const cacheGet = deps.cacheGet ?? storeGet;
    const cacheSet = deps.cacheSet ?? storeSet;
    const incrRate = deps.incrRate ?? storeIncrWithTtl;
    const incrSpend = deps.incrSpend ?? storeIncrFloatWithTtl;
    const getSpend = deps.getSpend ?? (async (k: string) => Number((await storeGet(k)) || '0'));

    router.get('/status', async (req: Request, res: Response) => {
        try {
            const userId = (req as any).user?.id;
            const settings = await getSettings(userId, 'general');
            const providers: string[] = [];
            if (settings?.openaiKey) providers.push('openai');
            if (settings?.geminiKey) providers.push('gemini');
            if (settings?.claudeKey) providers.push('claude');
            if (settings?.groqKey) providers.push('groq');
            return res.json({
                success: true,
                available: providers.length > 0,
                mode: 'managed_cloud',
                status: providers.length > 0 ? 'ready' : 'unconfigured',
                redundancyCount: providers.length,
            });
        } catch (err) {
            return sendRouteError(res, err, 'ai-status');
        }
    });

    const enforceAiRateAndBudget = async (req: Request, res: Response): Promise<{ spendKey: string; userId: string; reservedUsd?: number } | null> => {
        const user = (req as any).user || {};
        const userId = String(user.id || user.email || 'anonymous');

        const rateKey = `ai:rl:${userId}`;
        const reqCount = await incrRate(rateKey, RATE_LIMIT_WINDOW_SEC);
        if (reqCount > RATE_LIMIT_MAX_REQ) {
            res.status(429).json({
                success: false,
                code: 'RATE_LIMITED',
                error: 'Too many AI requests. Please wait a moment and try again.',
            });
            return null;
        }

        const billing = await checkBilling(userId, user.email).catch(() => null);
        const isTrial = Boolean(
            billing &&
            ((billing as any).isTrial || (billing as any).status === 'trial') &&
            !(billing as any).hasActiveSubscription,
        );
        const budgetCapUsd = isTrial ? TRIAL_CAP_USD : PAID_MONTHLY_CAP_USD;
        const spendKey = `ai:spend:${userId}:${monthBucket()}`;
        const reserveCostUsd = 0.005;

        // Atomic Redis Lua check-and-reserve eliminates concurrent burst overspend beyond cap.
        const adapter = getSharedCacheAdapter();
        if (!deps.getSpend && !deps.incrSpend && ((redis && redis.status === 'ready') || adapter?.evalScript)) {
            const lua = `
                local cur = tonumber(redis.call("get", KEYS[1]) or "0")
                local resv = tonumber(ARGV[1])
                local cap = tonumber(ARGV[2])
                if cur + resv > cap then
                    return -1
                end
                local next = redis.call("incrbyfloat", KEYS[1], resv)
                redis.call("expire", KEYS[1], tonumber(ARGV[3]))
                return next
            `;
            const out = redis && redis.status === 'ready'
                ? await redis.eval(lua, 1, spendKey, String(reserveCostUsd), String(budgetCapUsd), String(40 * 24 * 3600)).catch(() => null)
                : await adapter!.evalScript!(lua, 1, spendKey, String(reserveCostUsd), String(budgetCapUsd), String(40 * 24 * 3600)).catch(() => null);
            if (Number(out) === -1) {
                res.status(429).json({
                    success: false,
                    code: 'BUDGET_EXCEEDED',
                    error: isTrial
                        ? 'Your free-trial AI allowance has been reached. Upgrade your plan to continue.'
                        : 'Monthly AI fair-use allowance reached. Allowance resets next billing month.',
                });
                return null;
            }
            return { spendKey, userId, reservedUsd: Number(out) >= 0 ? reserveCostUsd : 0 };
        }

        const currentSpendUsd = await getSpend(spendKey);
        if (currentSpendUsd + reserveCostUsd > budgetCapUsd) {
            res.status(429).json({
                success: false,
                code: 'BUDGET_EXCEEDED',
                error: isTrial
                    ? 'Your free-trial AI allowance has been reached. Upgrade your plan to continue.'
                    : 'Monthly AI fair-use allowance reached. Allowance resets next billing month.',
            });
            return null;
        }
        // Synchronously reserve spend before yielding to LLM call so burst parallel requests cannot bypass budget
        await storeIncrFloatWithTtl(spendKey, reserveCostUsd, 40 * 24 * 3600);
        return { spendKey, userId, reservedUsd: reserveCostUsd };
    };

    const finalizeSpend = async (gate: { spendKey: string; reservedUsd?: number }, actualUsd: number) => {
        const delta = actualUsd - (gate.reservedUsd || 0);
        if (Math.abs(delta) > 0.000001) {
            await incrSpend(gate.spendKey, delta, 40 * 24 * 3600);
        }
    };

    router.post('/complete', async (req: Request, res: Response) => {
        try {
            const rawTask = String(req.body?.task || 'general').toLowerCase().trim();
            const task: CloudAiTask = (rawTask in TASK_POLICIES ? rawTask : 'general') as CloudAiTask;
            const policy = TASK_POLICIES[task];

            const systemPrompt = String(req.body?.systemPrompt || '').trim();
            const userPrompt = String(req.body?.userPrompt || '').trim();
            if (!userPrompt) {
                return res.status(400).json({ success: false, code: 'PROMPT_REQUIRED', error: 'userPrompt is required.' });
            }
            if (systemPrompt.length > MAX_SYSTEM_CHARS || userPrompt.length > MAX_USER_CHARS) {
                return res.status(413).json({ success: false, code: 'PROMPT_TOO_LARGE', error: 'Prompt exceeds allowed length.' });
            }

            const gate = await enforceAiRateAndBudget(req, res);
            if (!gate) return;
            const { spendKey, userId } = gate;

            let langDirective = '';
            const reqProjectId = typeof req.body?.projectId === 'string' ? req.body.projectId.trim() : '';
            if (reqProjectId && typeof (prisma as any).project?.findFirst === 'function') {
                const owned = await (prisma as any).project.findFirst({
                    where: { id: reqProjectId, userId },
                    select: { id: true },
                });
                if (!owned) {
                    return res.status(404).json({ success: false, code: 'PROJECT_NOT_FOUND', error: 'Project not found' });
                }
            }
            const explicitLang = req.body?.languageSpec ? ContentLanguageSpecSchema.safeParse(req.body.languageSpec) : null;
            if (explicitLang?.success) {
                langDirective = buildLanguageDirective(explicitLang.data, task === 'script' || task === 'director2d' ? 'video' : 'textPost');
            } else if (reqProjectId && userId && (task === 'script' || task === 'ideas' || task === 'trend')) {
                try {
                    const prof = await (prisma as any).brandVoiceProfile?.findFirst?.({
                        where: { userId, projectId: reqProjectId },
                        select: { metadata: true },
                    });
                    if (prof) {
                        const langs = getProjectContentLanguages(prof);
                        const fmt = task === 'script' ? 'video' : 'textPost';
                        langDirective = buildLanguageDirective(langs[fmt], fmt);
                    }
                } catch {}
            }

            const requestedMax = Number(req.body?.maxOutputTokens || policy.maxOutputTokens);
            const maxTokens = Math.max(64, Math.min(policy.maxOutputTokens, Number.isFinite(requestedMax) ? Math.floor(requestedMax) : policy.maxOutputTokens));
            const expectJson = Boolean(req.body?.expectJson);
            const temperatureRaw = Number(req.body?.temperature);
            const temperature = Number.isFinite(temperatureRaw) ? Math.max(0, Math.min(1.2, temperatureRaw)) : undefined;

            // Optional Redis response cache for repeatable tasks (trend / ideas), strictly isolated by userId + projectId.
            const allowCache = policy.cacheTtlSec > 0 && req.body?.noCache !== true;
            const cacheHash = allowCache
                ? `ai:cache:${task}:${crypto.createHash('sha256').update(`${userId || ''}\n${reqProjectId}\n${expectJson}\n${systemPrompt}\n${userPrompt}`).digest('hex')}`
                : null;
            if (cacheHash) {
                const cached = await cacheGet(cacheHash);
                if (cached) {
                    return res.json({
                        success: true,
                        text: cached,
                        cached: true,
                        engineLabel: '180 Cloud AI',
                        task,
                    });
                }
            }

            const settings = await getSettings(userId, policy.purpose);
            const baseSystem = langDirective ? `${systemPrompt}\n\n${langDirective}`.trim() : systemPrompt;
            const effectiveSystem = expectJson
                ? `${baseSystem}\n\nIMPORTANT: Return ONLY valid JSON matching the requested schema. No markdown fences or commentary.`.trim()
                : baseSystem;

            const configuredPrimary = String(process.env.AI_PROVIDER || '').toLowerCase().trim();
            const providerOrder =
                configuredPrimary && policy.providerOrder.includes(configuredPrimary) && task !== 'director2d'
                    ? [configuredPrimary, ...policy.providerOrder.filter((p) => p !== configuredPrimary)]
                    : policy.providerOrder;

            const result = await runGenerate(
                settings,
                userPrompt,
                {
                    system: effectiveSystem || undefined,
                    max_tokens: maxTokens,
                    temperature,
                    timeoutMs: task === 'director2d' || task === 'script' ? 45_000 : 25_000,
                },
                {
                    purpose: policy.purpose,
                    providerOrder,
                },
            );

            const estCost = estimateCallCostUsd(
                result.model,
                approxTokens(effectiveSystem + userPrompt),
                approxTokens(result.text),
            );
            await finalizeSpend(gate, estCost);

            if (cacheHash && result.text.trim()) {
                await cacheSet(cacheHash, result.text, policy.cacheTtlSec);
            }

            return res.json({
                success: true,
                text: result.text,
                cached: false,
                engineLabel: '180 Cloud AI',
                task,
                provider: result.provider,
                model: result.model,
                failoverUsed: result.attempts.length > 1,
            });
        } catch (err: any) {
            const peCode = err?.code;
            if (peCode === 'auth' || peCode === 'permission' || peCode === 'rate_limit' || peCode === 'overloaded' || peCode === 'timeout' || peCode === 'network') {
                return res.status(502).json({
                    success: false,
                    code: 'AI_PROVIDER_ERROR',
                    error: 'AI service is temporarily unavailable. Please try again in a moment.',
                });
            }
            if (/no ai providers/i.test(String(err?.message || ''))) {
                return res.status(503).json({
                    success: false,
                    code: 'AI_NOT_CONFIGURED',
                    error: 'AI service is not configured on the server yet.',
                });
            }
            return sendRouteError(res, err, 'cloud-ai-complete');
        }
    });

    // POST /api/v1/social-media/ai/transform — universal "Ask AI to Edit / Translate / Rewrite" for any content piece.
    router.post('/transform', async (req: Request, res: Response) => {
        try {
            const userId = (req as any).user?.id;
            if (!userId) return res.status(401).json({ success: false, code: 'UNAUTHORIZED', error: 'Authentication required' });

            const parsed = ContentTransformRequestSchema.safeParse(req.body || {});
            if (!parsed.success) {
                return res.status(400).json({ success: false, code: 'INVALID_INPUT', error: 'Provide contentType, currentContent, and instruction.' });
            }
            const serialized = JSON.stringify(parsed.data.currentContent ?? {});
            if (serialized.length > 16_000) {
                return res.status(413).json({ success: false, code: 'PAYLOAD_TOO_LARGE', error: 'Content is too large to transform in a single pass (max 16 KB).' });
            }

            const gate = await enforceAiRateAndBudget(req, res);
            if (!gate) return;

            let brandContext = '';
            if (parsed.data.projectId) {
                if (typeof (prisma as any).project?.findFirst === 'function') {
                    const owned = await (prisma as any).project.findFirst({
                        where: { id: parsed.data.projectId, userId },
                        select: { id: true },
                    });
                    if (!owned) {
                        return res.status(404).json({ success: false, code: 'PROJECT_NOT_FOUND', error: 'Project not found' });
                    }
                }
                const profile = await (prisma as any).brandVoiceProfile?.findFirst?.({
                    where: { userId, projectId: parsed.data.projectId },
                    select: { tone: true, targetAudience: true, forbiddenWords: true },
                });
                if (profile) {
                    brandContext = [
                        profile.tone ? `Tone: ${profile.tone}` : '',
                        profile.targetAudience ? `Audience: ${profile.targetAudience}` : '',
                        Array.isArray(profile.forbiddenWords) && profile.forbiddenWords.length
                            ? `Avoid: ${profile.forbiddenWords.join(', ')}`
                            : '',
                    ]
                        .filter(Boolean)
                        .join('\n');
                }
            }

            const result = await transformContentWithAI({
                companyId: userId,
                request: parsed.data,
                brandContext: brandContext || undefined,
            });
            await incrSpend(gate.spendKey, 0.002, 40 * 24 * 3600);
            return res.json({ success: true, ...result });
        } catch (err) {
            return sendRouteError(res, err, 'cloud-ai-transform');
        }
    });

    // POST /api/v1/social-media/ai/carousel-design — prompt-driven visual design spec for 1080x1350 carousel PNGs.
    router.post('/carousel-design', async (req: Request, res: Response) => {
        try {
            const userId = (req as any).user?.id;
            if (!userId) return res.status(401).json({ success: false, code: 'UNAUTHORIZED', error: 'Authentication required' });

            const parsed = CarouselDesignRequestSchema.safeParse(req.body || {});
            if (!parsed.success) {
                return res.status(400).json({ success: false, code: 'INVALID_INPUT', error: 'Invalid carousel design request.' });
            }

            const gate = await enforceAiRateAndBudget(req, res);
            if (!gate) return;

            const designSpec = await designCarouselFromPrompt({ companyId: userId, request: parsed.data });
            await incrSpend(gate.spendKey, 0.001, 40 * 24 * 3600);
            return res.json({ success: true, designSpec });
        } catch (err) {
            return sendRouteError(res, err, 'cloud-ai-carousel-design');
        }
    });

    // GET /api/v1/social-media/ai/carousel-templates — list project's saved custom carousel templates.
    router.get('/carousel-templates', async (req: Request, res: Response) => {
        try {
            const userId = (req as any).user?.id;
            if (!userId) return res.status(401).json({ success: false, code: 'UNAUTHORIZED', error: 'Authentication required' });
            const projectId = (await resolveHttpProjectScope(req, String(userId))) ?? '';
            const db = prisma as any;
            const [customRows, legacyRows]: [any[], any[]] = await Promise.all([
                db.carouselTemplate?.findMany?.({
                    where: { userId, projectId, isSystem: false },
                    orderBy: { updatedAt: 'desc' },
                }).catch(() => []) ?? [],
                db.videoAgentSkill?.findMany?.({
                    where: { userId, projectId, category: 'carousel_template' },
                    orderBy: { createdAt: 'desc' },
                }).catch(() => []) ?? [],
            ]);
            const seenIds = new Set<string>();
            const templates: any[] = [];
            for (const c of customRows || []) {
                seenIds.add(String(c.id));
                templates.push({
                    id: String(c.id),
                    name: String(c.name),
                    prompt: String(c.description || ''),
                    renderTier: String(c.renderTier || 'pro_visual'),
                    isFavorite: Boolean(c.isFavorite),
                    isDefault: Boolean(c.isDefault),
                    designSpec: c.designTokensJson || {},
                    createdAt: c.createdAt,
                });
            }
            for (const r of legacyRows || []) {
                if (seenIds.has(String(r.id))) continue;
                let designSpec: any = null;
                try {
                    designSpec = JSON.parse(String(r.instructionsMd || '{}'));
                } catch {}
                templates.push({
                    id: String(r.id),
                    name: String(r.name),
                    prompt: String(r.description || ''),
                    designSpec,
                    createdAt: r.createdAt,
                });
            }
            return res.json({ success: true, templates });
        } catch (err) {
            return sendRouteError(res, err, 'cloud-ai-carousel-templates-list');
        }
    });

    // POST /api/v1/social-media/ai/carousel-templates/preview — live AI preview of a custom template prompt before saving.
    router.post('/carousel-templates/preview', async (req: Request, res: Response) => {
        try {
            const userId = (req as any).user?.id;
            if (!userId) return res.status(401).json({ success: false, code: 'UNAUTHORIZED', error: 'Authentication required' });
            const rawPrompt = typeof req.body?.prompt === 'string' ? req.body.prompt.trim() : '';
            if (rawPrompt.length < 3) {
                return res.status(400).json({ success: false, code: 'INVALID_PROMPT', error: 'Describe the carousel template style you want (at least 3 chars).' });
            }
            const parsed = CarouselDesignRequestSchema.safeParse({
                prompt: rawPrompt,
                slides: Array.isArray(req.body?.slides) ? req.body.slides : [],
                creatorName: typeof req.body?.creatorName === 'string' ? req.body.creatorName : undefined,
                creatorHandle: typeof req.body?.creatorHandle === 'string' ? req.body.creatorHandle : undefined,
                rtl: Boolean(req.body?.rtl),
            });
            if (!parsed.success) {
                return res.status(400).json({ success: false, code: 'INVALID_INPUT', error: 'Invalid template preview prompt.' });
            }
            const gate = await enforceAiRateAndBudget(req, res);
            if (!gate) return;
            const designSpec = await designCarouselFromPrompt({ companyId: userId, request: parsed.data });
            await finalizeSpend(gate, 0.001);
            return res.json({ success: true, designSpec });
        } catch (err) {
            return sendRouteError(res, err, 'cloud-ai-carousel-template-preview');
        }
    });

    // POST /api/v1/social-media/ai/carousel-templates — save a custom AI carousel template to user's project.
    router.post('/carousel-templates', async (req: Request, res: Response) => {
        try {
            const userId = (req as any).user?.id;
            if (!userId) return res.status(401).json({ success: false, code: 'UNAUTHORIZED', error: 'Authentication required' });
            const gate = await enforceAiRateAndBudget(req, res);
            if (!gate) return;
            const projectId = (await resolveHttpProjectScope(req, String(userId), { fromBody: true })) ?? '';
            const name = typeof req.body?.name === 'string' ? req.body.name.trim() : '';
            const rawPrompt = typeof req.body?.prompt === 'string' ? req.body.prompt.trim() : '';
            if (name.length < 2) {
                return res.status(400).json({ success: false, code: 'INVALID_NAME', error: 'Enter a template name (min 2 chars).' });
            }
            if (rawPrompt.length < 3 && !req.body?.designSpec) {
                return res.status(400).json({ success: false, code: 'INVALID_PROMPT', error: 'Provide a style prompt or preview spec.' });
            }
            const designSpec = req.body?.designSpec && typeof req.body.designSpec === 'object'
                ? req.body.designSpec
                : await designCarouselFromPrompt({
                    companyId: userId,
                    request: CarouselDesignRequestSchema.parse({ prompt: rawPrompt || name, slides: [] }),
                });
            await finalizeSpend(gate, req.body?.designSpec ? 0 : 0.001);

            const db = prisma as any;
            if (typeof db.carouselTemplate?.create === 'function') {
                const created = await db.carouselTemplate.create({
                    data: {
                        userId,
                        projectId,
                        name: name.slice(0, 80),
                        category: 'Custom',
                        archetypeKey: 'custom_html',
                        renderTier: 'pro_visual',
                        description: rawPrompt.slice(0, 600) || name,
                        designTokensJson: designSpec || {},
                        isSystem: false,
                    },
                });
                return res.status(201).json({
                    success: true,
                    template: {
                        id: String(created.id),
                        name: String(created.name),
                        prompt: String(created.description || ''),
                        designSpec: { ...designSpec, presetId: created.id, designSummary: name },
                        createdAt: created.createdAt,
                    },
                });
            }
            const slugBase = name.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '').slice(0, 48) || 'carousel-tpl';
            const slug = `${slugBase}-${Date.now().toString(36).slice(-4)}`;
            const created = await db.videoAgentSkill.create({
                data: {
                    userId,
                    projectId,
                    slug,
                    name: name.slice(0, 80),
                    category: 'carousel_template',
                    description: rawPrompt.slice(0, 600) || name,
                    instructionsMd: JSON.stringify({ ...designSpec, presetId: slug, designSummary: name }),
                    tags: ['carousel_template'],
                },
            });
            return res.status(201).json({
                success: true,
                template: {
                    id: String(created.id),
                    name: String(created.name),
                    prompt: String(created.description || ''),
                    designSpec: { ...designSpec, presetId: slug, designSummary: name },
                    createdAt: created.createdAt,
                },
            });
        } catch (err) {
            return sendRouteError(res, err, 'cloud-ai-carousel-template-create');
        }
    });

    // POST /api/v1/social-media/ai/carousel-templates/:id/favorite — toggle favorite status on a carousel template for a project.
    router.post('/carousel-templates/:id/favorite', async (req: Request, res: Response) => {
        try {
            const userId = (req as any).user?.id;
            if (!userId) return res.status(401).json({ success: false, code: 'UNAUTHORIZED', error: 'Authentication required' });
            const projectId = String(req.body?.projectId || req.query.projectId || '').trim();
            const tplId = String(req.params.id);
            const db = prisma as any;
            const custom = await db.carouselTemplate?.findFirst?.({
                where: { id: tplId, userId, ...(projectId ? { projectId } : {}) },
            }).catch(() => null);
            if (custom) {
                const nextFav = typeof req.body?.favorite === 'boolean' ? req.body.favorite : !custom.isFavorite;
                await db.carouselTemplate.update({ where: { id: custom.id }, data: { isFavorite: nextFav } });
                return res.json({ success: true, templateId: tplId, isFavorite: nextFav });
            }
            const skillRow = await db.videoAgentSkill?.findFirst?.({
                where: { id: tplId, userId, category: 'carousel_template', ...(projectId ? { projectId } : {}) },
            }).catch(() => null);
            if (!skillRow) return res.status(404).json({ success: false, code: 'NOT_FOUND', error: 'Template not found' });
            const nextFav = typeof req.body?.favorite === 'boolean' ? req.body.favorite : true;
            if (projectId && db.agentMemory?.findFirst) {
                const memKey = `carousel:fav:${tplId}`;
                const existingMem = await db.agentMemory.findFirst({
                    where: { userId, projectId, kind: 'preference', key: memKey },
                }).catch(() => null);
                if (existingMem) {
                    await db.agentMemory.updateMany({
                        where: { id: existingMem.id, userId, projectId },
                        data: { text: nextFav ? `Favorite carousel template ${tplId}` : `Unfavorited ${tplId}`, payload: { templateId: tplId, favorite: nextFav } },
                    }).catch(() => {});
                } else {
                    await db.agentMemory.create({
                        data: {
                            userId, projectId, kind: 'preference', scope: 'creative',
                            key: memKey,
                            text: nextFav ? `Favorite carousel template ${tplId}` : `Unfavorited ${tplId}`,
                            payload: { templateId: tplId, favorite: nextFav },
                        },
                    }).catch(() => {});
                }
            }
            return res.json({ success: true, templateId: tplId, isFavorite: nextFav });
        } catch (err) {
            return sendRouteError(res, err, 'cloud-ai-carousel-template-favorite');
        }
    });

    // PATCH /api/v1/social-media/ai/carousel-templates/:id — update custom template name/prompt/spec.
    router.patch('/carousel-templates/:id', async (req: Request, res: Response) => {
        try {
            const userId = (req as any).user?.id;
            if (!userId) return res.status(401).json({ success: false, code: 'UNAUTHORIZED', error: 'Authentication required' });
            const tplId = String(req.params.id);
            const db = prisma as any;
            const custom = await db.carouselTemplate?.findFirst?.({ where: { id: tplId, userId } }).catch(() => null);
            if (custom) {
                const data: Record<string, any> = {};
                if (typeof req.body?.name === 'string' && req.body.name.trim().length >= 2) data.name = req.body.name.trim().slice(0, 80);
                if (typeof req.body?.prompt === 'string') data.description = req.body.prompt.trim().slice(0, 600);
                if (typeof req.body?.isFavorite === 'boolean') data.isFavorite = req.body.isFavorite;
                await db.carouselTemplate.updateMany({ where: { id: custom.id, userId }, data });
                const updated = await db.carouselTemplate.findFirst({ where: { id: custom.id, userId } });
                return res.json({ success: true, template: updated });
            }
            const existing = await db.videoAgentSkill?.findFirst?.({
                where: { id: tplId, userId, category: 'carousel_template' },
            }).catch(() => null);
            if (!existing) return res.status(404).json({ success: false, code: 'NOT_FOUND', error: 'Template not found' });
            const data: Record<string, any> = {};
            if (typeof req.body?.name === 'string' && req.body.name.trim().length >= 2) data.name = req.body.name.trim().slice(0, 80);
            if (typeof req.body?.prompt === 'string') data.description = req.body.prompt.trim().slice(0, 600);
            if (req.body?.designSpec && typeof req.body.designSpec === 'object') data.instructionsMd = JSON.stringify(req.body.designSpec);
            const updated = await db.videoAgentSkill.update({ where: { id: existing.id }, data });
            return res.json({ success: true, template: { id: String(updated.id), name: String(updated.name), prompt: String(updated.description || '') } });
        } catch (err) {
            return sendRouteError(res, err, 'cloud-ai-carousel-template-patch');
        }
    });

    // GET /api/v1/social-media/ai/carousel-templates/sessions/:sessionId — poll a carousel render/build session scoped by user.
    router.get('/carousel-templates/sessions/:sessionId', async (req: Request, res: Response) => {
        try {
            const userId = (req as any).user?.id;
            if (!userId) return res.status(401).json({ success: false, code: 'UNAUTHORIZED', error: 'Authentication required' });
            const db = prisma as any;
            const session = await db.carouselRenderSession?.findFirst?.({
                where: { id: String(req.params.sessionId), userId },
            }).catch(() => null);
            if (!session) return res.status(404).json({ success: false, code: 'NOT_FOUND', error: 'Carousel session not found' });
            return res.json({ success: true, session });
        } catch (err) {
            return sendRouteError(res, err, 'cloud-ai-carousel-session-get');
        }
    });

    // DELETE /api/v1/social-media/ai/carousel-templates/:id — delete a user's saved custom carousel template.
    router.delete('/carousel-templates/:id', async (req: Request, res: Response) => {
        try {
            const userId = (req as any).user?.id;
            if (!userId) return res.status(401).json({ success: false, code: 'UNAUTHORIZED', error: 'Authentication required' });
            const projectId = typeof req.query.projectId === 'string' ? req.query.projectId.trim() : '';
            const tplId = String(req.params.id);
            const db = prisma as any;
            const custom = await db.carouselTemplate?.findFirst?.({
                where: { id: tplId, userId, ...(projectId ? { projectId } : {}), isSystem: false },
                select: { id: true },
            }).catch(() => null);
            if (custom) {
                await db.carouselTemplate.deleteMany({ where: { id: custom.id, userId } });
                await db.carouselTemplateCapsule?.deleteMany?.({ where: { userId, templateId: custom.id } }).catch(() => {});
                return res.json({ success: true, deletedId: custom.id });
            }
            const existing = await db.videoAgentSkill?.findFirst?.({
                where: {
                    id: tplId,
                    userId,
                    category: 'carousel_template',
                    ...(projectId ? { projectId } : {}),
                },
                select: { id: true },
            }).catch(() => null);
            if (!existing) return res.status(404).json({ success: false, code: 'NOT_FOUND', error: 'Template not found' });
            await db.videoAgentSkill.delete({ where: { id: existing.id } });
            return res.json({ success: true, deletedId: existing.id });
        } catch (err) {
            return sendRouteError(res, err, 'cloud-ai-carousel-template-delete');
        }
    });

    return router;
}

export default createCloudAiRouter();
