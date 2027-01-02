/**
 * ContentAutomationRunner & ContentAutomationService.
 *
 * Automatically turns scheduled CalendarContentPiece rows (or freshly generated on-brand copy when
 * sourceMode === 'calendar_or_generate') into ready-to-publish 1080×1350 (4:5) JPEG carousels and
 * text posts, schedules them for the user's exact configured time slots, enforces strict idempotency
 * via `automationSlotKey`, honors daily caps, and writes user-facing Notification rows at every stage.
 */
import crypto from 'crypto';
import type { CreativeBrand } from '../creative/brand';
import { toCreativeBrand } from '../creative/brand';
import { compileCarousel } from '../creative/carousel-compiler';
import { designCarousel, type CreativeLlm } from '../creative/carousel-design-agent';
import { MIN_SLIDES, MAX_SLIDES, normalizeSlides, type Slide } from '../creative/carousel-schema';
import type { AssetStore } from '../creative/creative.service';
import { getDb, timing } from '../publishing/http';
import { dispatchSocialNotification } from '../notifications/notification-dispatcher';
import {
    AUTOMATION_DESIGN_PRESETS,
    CONTENT_AUTOMATION_CAPABILITIES,
    ContentAutomationConfig,
    ContentAutomationConfigSchema,
    buildAutomationSlotKey,
    computeNextAutomationSlot,
    getLocalDateParts,
    readContentAutomationConfig,
    validateAutomationCapabilities,
    zonedTimeToUtc,
} from './content-automation.schema';

export class ContentAutomationError extends Error {
    constructor(public status: number, public code: string, message: string) {
        super(message);
        this.name = 'ContentAutomationError';
    }
}

export interface AutomationContext {
    userId: string;
    projectId: string;
}

export interface AutomationDeps {
    db?: any;
    assetStore?: AssetStore | null;
    loadBrand?: (projectId: string, userId: string) => Promise<CreativeBrand>;
    getLlm?: (userId: string) => Promise<CreativeLlm | null>;
    now?: () => Date;
    log?: (msg: string) => void;
    /** Maximum lateness (minutes) before a missed slot is skipped instead of burst-posting stale content. */
    missedGraceMinutes?: number;
}

export interface AutomationTickSummary {
    projectsChecked: number;
    generated: Array<{ projectId: string; postId: string; kind: 'carousel' | 'text'; slotKey: string; status: string }>;
    skippedMissed: Array<{ projectId: string; slotKey: string }>;
    errors: Array<{ projectId: string; error: string }>;
}

const DEFAULT_MISSED_GRACE_MINUTES = 45;

let registeredAssetStore: AssetStore | null = null;
export function setAutomationAssetStore(store: AssetStore | null) {
    registeredAssetStore = store;
}

function asObj(v: unknown): Record<string, any> {
    if (typeof v === 'string') {
        try { return JSON.parse(v) || {}; } catch { return {}; }
    }
    return v && typeof v === 'object' && !Array.isArray(v) ? (v as Record<string, any>) : {};
}

function defaultLoadBrand(projectId: string, userId: string): Promise<CreativeBrand> {
    // eslint-disable-next-line @typescript-eslint/no-var-requires
    const { getProjectBrandConsciousness } = require('../brand-consciousness');
    const db = getDb();
    return getProjectBrandConsciousness(projectId, userId).then(async (profile: any) => {
        const account = await db.socialAccount
            .findFirst({ where: { projectId, userId, isActive: true }, orderBy: [{ createdAt: 'asc' }], select: { username: true } })
            .catch(() => null);
        return toCreativeBrand(profile, { handle: account?.username || undefined });
    });
}

async function defaultGetLlm(userId: string): Promise<CreativeLlm | null> {
    try {
        // eslint-disable-next-line @typescript-eslint/no-var-requires
        const { AICompanyConfigService, aiProviderService } = require('@workspace/ai');
        const { settings } = await AICompanyConfigService.getCompanyAISettings(userId);
        const probe = await aiProviderService.getClient(settings);
        if (!probe) return null;
        return {
            generate: async (prompt: string, options?: any) => {
                const out = await aiProviderService.generateWithFailover(settings, prompt, options || {}, { purpose: 'general' });
                return out.text;
            },
        };
    } catch {
        return null;
    }
}

/** Extracts Slide[] deterministically from a calendar piece when present (zero LLM cost). */
export function extractSlidesFromPiece(piece: any, targetCount = 6): Slide[] | null {
    const script = asObj(piece?.videoScriptOrHooks);
    const rawSlides = Array.isArray(script.carouselSlides) && script.carouselSlides.length
        ? script.carouselSlides
        : Array.isArray(script.carouselBrief?.slides) && script.carouselBrief.slides.length
            ? script.carouselBrief.slides
            : null;
    if (rawSlides && rawSlides.length >= 2) {
        const mapped: Slide[] = rawSlides.slice(0, MAX_SLIDES).map((s: any, idx: number, arr: any[]) => ({
            layout: (s.layout && ['cover', 'point', 'quote', 'stat', 'list', 'cta'].includes(s.layout))
                ? s.layout
                : idx === 0
                    ? 'cover'
                    : idx === arr.length - 1
                        ? 'cta'
                        : 'point',
            title: String(s.title || s.headline || `Slide ${idx + 1}`).trim().slice(0, 160),
            body: String(s.body || s.text || s.copy || '').trim().slice(0, 600),
            imagePrompt: null,
            emphasis: typeof s.emphasis === 'string' && s.emphasis.trim() ? s.emphasis.trim().slice(0, 80) : null,
        }));
        return normalizeSlides(mapped);
    }

    // Fallback: deterministic split from piece headline + body paragraphs/bullets (no fake text invented).
    const headline = String(piece?.headline || '').trim();
    const copy = String(piece?.adCopyFull || '').trim();
    if (!headline || copy.length < 40) return null;
    const chunks = copy
        .split(/\n{2,}|\n[-•*]\s*|\n\d+[.)]\s*/g)
        .map((c) => c.trim())
        .filter((c) => c.length >= 12);
    if (chunks.length < 2) return null;

    const maxBody = Math.max(2, Math.min(targetCount - 2, chunks.length));
    const slides: Slide[] = [
        { layout: 'cover', title: headline.slice(0, 140), body: (piece?.pillar ? String(piece.pillar) : '').slice(0, 120), imagePrompt: null, emphasis: null },
        ...chunks.slice(0, maxBody).map((c, idx) => {
            const [firstLine, ...rest] = c.split(/\n/);
            const title = firstLine.slice(0, 96).trim() || `Key Point ${idx + 1}`;
            const body = rest.join(' ').trim() || (c.length > 96 ? c.slice(96).trim() : '');
            return { layout: 'point' as const, title, body: body.slice(0, 420), imagePrompt: null, emphasis: null };
        }),
        { layout: 'cta', title: String(piece?.callToAction || 'Save this for later').slice(0, 120), body: 'Follow for more practical playbooks.', imagePrompt: null, emphasis: null },
    ];
    if (slides.length < MIN_SLIDES) return null;
    return normalizeSlides(slides);
}

/** Applies the creator's chosen preset colors cleanly over brand identity without mutating stored brand data. */
function applyDesignPreset(brand: CreativeBrand, presetId: string): CreativeBrand {
    const preset = AUTOMATION_DESIGN_PRESETS[presetId];
    if (!preset) return brand;
    return {
        ...brand,
        colors: {
            primary: preset.primary,
            accent: preset.accent,
            background: preset.background,
            text: preset.ink,
        },
    };
}

function normalizeHashtagBlock(raw?: string): string {
    const s = String(raw || '').trim();
    if (!s) return '';
    let list: string[] = [];
    if (s.startsWith('[')) {
        try {
            const arr = JSON.parse(s);
            if (Array.isArray(arr)) list = arr.map((x) => String(x || ''));
        } catch {}
    }
    if (list.length === 0) {
        list = s.replace(/[\[\]"]/g, '').split(/[\s,]+/);
    }
    return list
        .map((t) => t.trim().replace(/^["'\[\]]+|["'\[\]]+$/g, ''))
        .filter(Boolean)
        .map((t) => (t.startsWith('#') ? t : `#${t}`))
        .join(' ');
}

function formatTextCaption(headline: string, body: string, hashtags?: string, cta?: string): string {
    const cleanTags = normalizeHashtagBlock(hashtags);
    return [headline.trim(), body.trim(), cta?.trim(), cleanTags]
        .filter((s): s is string => Boolean(s && s.length > 0))
        .join('\n\n')
        .slice(0, 2900);
}

export class ContentAutomationService {
    private deps: Required<Pick<AutomationDeps, 'now' | 'log'>> & AutomationDeps;

    constructor(deps: AutomationDeps = {}) {
        this.deps = {
            now: () => new Date(timing.now()),
            log: (msg: string) => console.log(msg),
            ...deps,
        };
    }

    private db() {
        return this.deps.db ?? getDb();
    }

    private async requireProject(ctx: AutomationContext) {
        if (!ctx.userId) throw new ContentAutomationError(401, 'UNAUTHORIZED', 'User context required.');
        const project = await this.db().project.findFirst({
            where: { id: ctx.projectId, userId: ctx.userId },
        });
        if (!project || project.deletedAt) {
            throw new ContentAutomationError(404, 'PROJECT_NOT_FOUND', 'Project not found.');
        }
        return project;
    }

    async getCapabilities(ctx: AutomationContext) {
        await this.requireProject(ctx);
        const accounts = await this.db().socialAccount.findMany({
            where: { projectId: ctx.projectId, userId: ctx.userId, isActive: true },
            select: {
                id: true,
                platform: true,
                accountName: true,
                username: true,
                profileImageUrl: true,
                reauthRequired: true,
            },
            orderBy: [{ createdAt: 'asc' }],
        });
        return {
            capabilities: CONTENT_AUTOMATION_CAPABILITIES,
            designPresets: Object.entries(AUTOMATION_DESIGN_PRESETS).map(([id, p]) => ({ id, ...p })),
            accounts,
        };
    }

    async getSettings(ctx: AutomationContext) {
        const project = await this.requireProject(ctx);
        const profile = await this.db().brandVoiceProfile.findFirst({
            where: { projectId: ctx.projectId, userId: ctx.userId },
        });
        const socialSettings = asObj(project.socialSettings);
        const fallbackTz = typeof socialSettings.defaultTimezone === 'string' ? socialSettings.defaultTimezone : 'UTC';
        const config = readContentAutomationConfig(profile?.metadata, fallbackTz);
        const now = this.deps.now();
        const localToday = getLocalDateParts(now, config.timezone);
        const startOfDayUtc = zonedTimeToUtc(localToday.dateStr, '00:00', config.timezone);

        const recentPosts = await this.db().socialPost.findMany({
            where: { projectId: ctx.projectId, userId: ctx.userId, createdAt: { gte: startOfDayUtc } },
            orderBy: [{ createdAt: 'desc' }],
            take: 500,
            select: { id: true, status: true, createdAt: true, metadata: true },
        }).catch(() => []);
        const runsToday = recentPosts.filter((p: any) => {
            const m = asObj(p.metadata);
            return m.source === 'content_automation' && new Date(p.createdAt) >= startOfDayUtc;
        }).length;

        return {
            config,
            runsToday,
            nextSlot: computeNextAutomationSlot(config, now),
            capabilities: CONTENT_AUTOMATION_CAPABILITIES,
        };
    }

    async saveSettings(ctx: AutomationContext, raw: unknown) {
        await this.requireProject(ctx);
        const parsed = ContentAutomationConfigSchema.safeParse(raw ?? {});
        if (!parsed.success) {
            const msg = parsed.error.issues.slice(0, 5).map((i) => `${i.path.join('.') || 'body'}: ${i.message}`).join('; ');
            throw new ContentAutomationError(400, 'INVALID_INPUT', msg);
        }
        const config = parsed.data;
        const capErrors = validateAutomationCapabilities(config);
        if (capErrors.length > 0) {
            throw new ContentAutomationError(400, 'UNSUPPORTED_FORMAT', capErrors.join(' '));
        }
        // Clear pausedReason when user explicitly re-saves/re-enables settings.
        if (config.enabled) config.pausedReason = null;

        // Validate every explicit accountId belongs to this exact (userId, projectId), platform, and is enabled.
        const checkAccountMap = async (label: string, ids: Record<string, string>, selectedPlatforms: string[]) => {
            const allowedSet = new Set(selectedPlatforms.map((p) => p.toLowerCase()));
            for (const [plat, accId] of Object.entries(ids || {})) {
                if (!accId) continue;
                if (!allowedSet.has(plat.toLowerCase())) {
                    throw new ContentAutomationError(
                        400,
                        'INVALID_ACCOUNT',
                        `Selected ${label} account for ${plat} is not included in selected platforms.`,
                    );
                }
                const acc = await this.db().socialAccount.findFirst({
                    where: { id: accId, userId: ctx.userId, projectId: ctx.projectId, isActive: true },
                });
                if (!acc || String(acc.platform || '').toLowerCase() !== plat.toLowerCase()) {
                    throw new ContentAutomationError(
                        400,
                        'INVALID_ACCOUNT',
                        `Selected ${label} account for ${plat} is not connected to this project.`,
                    );
                }
            }
        };
        await checkAccountMap('carousel', config.carousel.accountIds, config.carousel.platforms);
        await checkAccountMap('text post', config.textPost.accountIds, config.textPost.platforms);

        const existing = await this.db().brandVoiceProfile.findFirst({
            where: { projectId: ctx.projectId, userId: ctx.userId },
        });
        const prevMeta = asObj(existing?.metadata);
        const nextMeta = { ...prevMeta, contentAutomation: config };

        if (existing) {
            await this.db().brandVoiceProfile.update({
                where: { id: existing.id },
                data: { metadata: nextMeta },
            });
        } else {
            await this.db().brandVoiceProfile.create({
                data: {
                    userId: ctx.userId,
                    projectId: ctx.projectId,
                    tone: '',
                    targetAudience: '',
                    metadata: nextMeta,
                },
            });
        }
        return this.getSettings(ctx);
    }

    async getHistory(ctx: AutomationContext, limit = 30) {
        await this.requireProject(ctx);
        const posts = await this.db().socialPost.findMany({
            where: { projectId: ctx.projectId, userId: ctx.userId },
            include: { variants: true },
            orderBy: [{ createdAt: 'desc' }],
            take: Math.min(100, Math.max(limit * 3, 50)),
        });
        const items = posts
            .filter((p: any) => asObj(p.metadata).source === 'content_automation')
            .slice(0, limit)
            .map((p: any) => {
                const m = asObj(p.metadata);
                return {
                    id: p.id,
                    title: p.title,
                    mediaType: p.mediaType,
                    status: p.status,
                    scheduledFor: p.scheduledFor,
                    publishedAt: p.publishedAt,
                    publishedLinks: p.publishedLinks,
                    errorMessage: p.errorMessage,
                    thumbnailUrl: p.thumbnailUrl,
                    mediaUrls: p.mediaUrls,
                    automationKind: m.automationKind || p.mediaType,
                    automationMode: m.automationMode || 'draft_for_review',
                    autoPosted: Boolean(m.autoPosted || p.status === 'published'),
                    automationSlotKey: m.automationSlotKey || null,
                    platforms: (p.variants || []).map((v: any) => ({
                        platform: v.platform,
                        status: v.publishStatus,
                        url: v.externalUrl || null,
                        error: v.lastError || null,
                    })),
                };
            });
        return { items };
    }

    /** Manually triggers one automation slot right now (always safe draft by default unless forceAutoPublish: true). */
    async runNow(
        ctx: AutomationContext,
        opts: { kind: 'carousel' | 'text'; forceDraft?: boolean },
    ) {
        await this.requireProject(ctx);
        const { config } = await this.getSettings(ctx);
        const now = this.deps.now();
        const local = getLocalDateParts(now, config.timezone);
        const hhmm = `${String(local.hour).padStart(2, '0')}:${String(local.minute).padStart(2, '0')}`;
        const slotKey = `manual|${local.dateStr}|${opts.kind}|${hhmm}|${crypto.randomUUID().slice(0, 6)}`;
        const runner = new ContentAutomationRunner(this.deps);
        const effectiveConfig: ContentAutomationConfig = opts.forceDraft !== false
            ? { ...config, mode: 'draft_for_review' }
            : config;
        return runner.executeSlot({
            userId: ctx.userId,
            projectId: ctx.projectId,
            config: effectiveConfig,
            kind: opts.kind,
            slotDateStr: local.dateStr,
            slotTime: hhmm,
            scheduledFor: new Date(now.getTime() + 60_000),
            slotKey,
            allowEmptyCalendarFallback: true,
        });
    }
}

const MAX_SLOT_RETRIES = 3;
const SLOT_RETRY_BACKOFF_MINUTES = [1, 5, 15];

function parseSlotStateMap(rawMeta: unknown): {
    slotRetries: Record<string, { count: number; nextRetryAt: string; lastError?: string }>;
    skippedSlots: Record<string, { at: string; error?: string }>;
} {
    const obj = asObj(rawMeta);
    const state = asObj(obj.contentAutomationState);
    return {
        slotRetries: asObj(state.slotRetries),
        skippedSlots: asObj(state.skippedSlots),
    };
}

export class ContentAutomationRunner {
    private deps: Required<Pick<AutomationDeps, 'now' | 'log' | 'missedGraceMinutes'>> & AutomationDeps;
    private memorySlotStates = new Map<string, {
        slotRetries: Record<string, { count: number; nextRetryAt: string; lastError?: string }>;
        skippedSlots: Record<string, { at: string; error?: string }>;
    }>();

    constructor(deps: AutomationDeps = {}) {
        this.deps = {
            now: () => new Date(timing.now()),
            log: (msg: string) => console.log(msg),
            missedGraceMinutes: DEFAULT_MISSED_GRACE_MINUTES,
            ...deps,
        };
    }

    private db() {
        return this.deps.db ?? getDb();
    }

    private assetStore(): AssetStore | null {
        return this.deps.assetStore ?? registeredAssetStore;
    }

    private async notify(userId: string | null | undefined, data: { projectId?: string | null; type: string; title: string; message: string; link?: string }) {
        if (!userId) return;
        if (this.deps.db?.notification?.create) {
            await this.deps.db.notification
                .create({
                    data: {
                        userId,
                        projectId: data.projectId ?? null,
                        type: data.type,
                        title: data.title.slice(0, 180),
                        message: data.message.slice(0, 1000),
                        link: data.link ?? undefined,
                    },
                })
                .catch(() => null);
            return;
        }
        await dispatchSocialNotification({
            userId,
            projectId: data.projectId ?? null,
            type: data.type,
            category: 'calendarAndPosts',
            title: data.title.slice(0, 180),
            message: data.message.slice(0, 1000),
            route: data.link ?? '/planner',
            link: data.link ?? undefined,
        }).catch(() => null);
    }

    /** Called every scheduler tick (30s). Idempotent and safe across restarts. */
    async tick(): Promise<AutomationTickSummary> {
        const db = this.db();
        const summary: AutomationTickSummary = { projectsChecked: 0, generated: [], skippedMissed: [], errors: [] };
        if (!db.brandVoiceProfile?.findMany) return summary;

        const profiles = await db.brandVoiceProfile.findMany({
            include: { project: true },
            take: 200,
        }).catch(() => []);

        const now = this.deps.now();
        for (const profile of profiles) {
            if (!profile.project || profile.project.deletedAt) continue;
            const socialSettings = asObj(profile.project.socialSettings);
            const fallbackTz = typeof socialSettings.defaultTimezone === 'string' ? socialSettings.defaultTimezone : 'UTC';
            const config = readContentAutomationConfig(profile.metadata, fallbackTz);
            if (!config.enabled || config.pausedReason) continue;
            summary.projectsChecked += 1;

            try {
                await this.processProject(profile, config, now, summary);
            } catch (err: any) {
                const msg = err?.message || String(err);
                summary.errors.push({ projectId: profile.projectId, error: msg });
                this.deps.log(`[ContentAutomation] project ${profile.projectId} error: ${msg}`);
                const ownerUserId = profile.project?.createdById || profile.project?.ownerId || null;
                if (ownerUserId) {
                    await this.notify(ownerUserId, {
                        projectId: profile.projectId,
                        type: 'auto_post_failed',
                        title: 'Auto-Post run failed',
                        message: `Automation hit an error: ${msg.slice(0, 300)}`,
                        link: `/projects/${profile.projectId}/auto-publish`,
                    });
                }
            }
        }
        return summary;
    }

    private async processProject(
        profile: any,
        config: ContentAutomationConfig,
        now: Date,
        summary: AutomationTickSummary,
    ) {
        const db = this.db();
        const userId = profile.userId;
        const projectId = profile.projectId;
        const local = getLocalDateParts(now, config.timezone);
        if (!config.daysOfWeek.includes(local.dayOfWeek)) return;

        // Owner/author fallback for notifications & createdById
        const ownerUserId = profile.project?.createdById || profile.project?.ownerId || userId || (
            await db.socialPost.findFirst({ where: { projectId, userId, createdById: { not: null } }, orderBy: [{ createdAt: 'desc' }], select: { createdById: true } }).catch(() => null)
        )?.createdById || null;

        const existingPosts = await db.socialPost.findMany({
            where: { projectId, userId },
            orderBy: [{ createdAt: 'desc' }],
            take: 500,
            select: { id: true, metadata: true, createdAt: true },
        });
        const usedSlotKeys = new Set<string>();
        const startOfDayUtc = zonedTimeToUtc(local.dateStr, '00:00', config.timezone);
        let runsToday = 0;
        for (const p of existingPosts) {
            const m = asObj(p.metadata);
            if (m.source === 'content_automation') {
                if (typeof m.automationSlotKey === 'string') usedSlotKeys.add(m.automationSlotKey);
                if (new Date(p.createdAt) >= startOfDayUtc) runsToday += 1;
            }
        }

        const slotDefs: Array<{ kind: 'carousel' | 'text'; time: string; platforms: string[]; leadMs: number }> = [];
        if (config.carousel.enabled && config.carousel.platforms.length > 0) {
            for (const time of config.carousel.times) {
                slotDefs.push({ kind: 'carousel', time, platforms: config.carousel.platforms, leadMs: config.carousel.prepareLeadMinutes * 60_000 });
            }
        }
        if (config.textPost.enabled && config.textPost.platforms.length > 0) {
            for (const time of config.textPost.times) {
                slotDefs.push({ kind: 'text', time, platforms: config.textPost.platforms, leadMs: 15 * 60_000 });
            }
        }

        const stateKey = `${userId}:${projectId}`;
        const persistedState = parseSlotStateMap(profile.metadata);
        const memState = this.memorySlotStates.get(stateKey);
        const slotState = {
            slotRetries: { ...(memState?.slotRetries || {}), ...persistedState.slotRetries },
            skippedSlots: { ...(memState?.skippedSlots || {}), ...persistedState.skippedSlots },
        };
        let stateDirty = false;

        for (const slot of slotDefs) {
            if (runsToday >= config.maxAutoPostsPerDay) break;
            const slotKey = buildAutomationSlotKey(local.dateStr, slot.kind, slot.time);
            if (usedSlotKeys.has(slotKey) || slotState.skippedSlots[slotKey]) continue;

            const retryEntry = slotState.slotRetries[slotKey];
            if (retryEntry?.nextRetryAt && new Date(retryEntry.nextRetryAt).getTime() > now.getTime()) {
                continue;
            }

            const scheduledUtc = zonedTimeToUtc(local.dateStr, slot.time, config.timezone);
            const deltaMs = scheduledUtc.getTime() - now.getTime();
            const graceMs = this.deps.missedGraceMinutes * 60_000;

            // Too early (not inside prepareLeadMinutes window yet).
            if (deltaMs > slot.leadMs) continue;
            // Missed window (server was down > graceMinutes past slot) -> never burst-post stale content.
            if (deltaMs < -graceMs) {
                usedSlotKeys.add(slotKey);
                summary.skippedMissed.push({ projectId, slotKey });
                continue;
            }

            try {
                const created = await this.executeSlot({
                    userId: userId || ownerUserId,
                    projectId,
                    notifyUserId: ownerUserId,
                    config,
                    kind: slot.kind,
                    slotDateStr: local.dateStr,
                    slotTime: slot.time,
                    scheduledFor: scheduledUtc.getTime() > now.getTime() ? scheduledUtc : now,
                    slotKey,
                    allowEmptyCalendarFallback: config.sourceMode === 'calendar_or_generate',
                });
                if (created) {
                    usedSlotKeys.add(slotKey);
                    if (slotState.slotRetries[slotKey]) {
                        delete slotState.slotRetries[slotKey];
                        stateDirty = true;
                    }
                    runsToday += 1;
                    summary.generated.push({ projectId, postId: created.post.id, kind: slot.kind, slotKey, status: created.post.status });
                }
            } catch (slotErr: any) {
                const msg = String(slotErr?.message || slotErr);
                summary.errors.push({ projectId, error: `${slotKey}: ${msg}` });
                const nextCount = Number(slotState.slotRetries[slotKey]?.count || 0) + 1;
                if (nextCount < MAX_SLOT_RETRIES) {
                    const backoffMin = SLOT_RETRY_BACKOFF_MINUTES[Math.min(nextCount - 1, SLOT_RETRY_BACKOFF_MINUTES.length - 1)];
                    slotState.slotRetries[slotKey] = {
                        count: nextCount,
                        nextRetryAt: new Date(now.getTime() + backoffMin * 60_000).toISOString(),
                        lastError: msg.slice(0, 400),
                    };
                    stateDirty = true;
                } else {
                    delete slotState.slotRetries[slotKey];
                    slotState.skippedSlots[slotKey] = {
                        at: now.toISOString(),
                        error: msg.slice(0, 400),
                    };
                    usedSlotKeys.add(slotKey);
                    stateDirty = true;
                    await this.notify(ownerUserId, {
                        projectId,
                        type: 'auto_post_failed',
                        title: `Auto-${slot.kind} skipped after ${MAX_SLOT_RETRIES} retries`,
                        message: `${local.dateStr} ${slot.time} failed: ${msg.slice(0, 260)}. Remaining dates continue automatically.`,
                        link: `/planner`,
                    });
                }
            }
        }

        if (stateDirty) {
            this.memorySlotStates.set(stateKey, slotState);
            if (typeof db.brandVoiceProfile?.update === 'function') {
                const baseMeta = asObj(profile.metadata);
                await db.brandVoiceProfile
                    .update({
                        where: { id: profile.id },
                        data: {
                            metadata: {
                                ...baseMeta,
                                contentAutomationState: slotState,
                            },
                        },
                    })
                    .catch(() => null);
            }
        }
    }

    async executeSlot(params: {
        userId: string;
        projectId: string;
        notifyUserId?: string | null;
        config: ContentAutomationConfig;
        kind: 'carousel' | 'text';
        slotDateStr: string;
        slotTime: string;
        scheduledFor: Date;
        slotKey: string;
        allowEmptyCalendarFallback: boolean;
    }): Promise<{ post: any; mediaUrls: string[]; pieceId: string | null } | null> {
        const db = this.db();
        const { userId, projectId, config, kind } = params;
        const notifyUserId = params.notifyUserId ?? userId;

        // 1. Validate platforms strictly against official capability matrix
        const requestedPlatforms = kind === 'carousel' ? config.carousel.platforms : config.textPost.platforms;
        const allowedPlatforms = requestedPlatforms.filter((p) => {
            const cap = CONTENT_AUTOMATION_CAPABILITIES.find((c) => c.platform === p);
            return cap ? (kind === 'carousel' ? cap.supportsCarousel : cap.supportsTextPost) : false;
        });
        if (!allowedPlatforms.length) return null;

        // 2. Find matching scheduled CalendarContentPiece in the active calendar (DST-safe wall-clock day range)
        const [yy, mm, dd] = params.slotDateStr.split('-').map(Number);
        const nextDayObj = new Date(Date.UTC(yy, (mm || 1) - 1, (dd || 1) + 1));
        const nextDateStr = `${nextDayObj.getUTCFullYear()}-${String(nextDayObj.getUTCMonth() + 1).padStart(2, '0')}-${String(nextDayObj.getUTCDate()).padStart(2, '0')}`;
        const dayStart = zonedTimeToUtc(params.slotDateStr, '00:00', config.timezone);
        const dayEnd = zonedTimeToUtc(nextDateStr, '00:00', config.timezone);
        const candidates = db.calendarContentPiece?.findMany
            ? await db.calendarContentPiece.findMany({
                where: { userId, calendar: { userId, projectId }, dateScheduled: { gte: dayStart, lt: dayEnd } },
                include: { socialPost: true },
                take: 30,
            }).catch(() => [])
            : [];

        const matchesKind = (piece: any) => {
            const t = String(piece.contentType || '').toLowerCase();
            if (kind === 'carousel') return t.includes('carousel') || t === 'slides';
            return t === 'text' || t === 'post' || t === 'thread' || t === 'static' || t.includes('text');
        };
        const piece = candidates.find((p: any) => matchesKind(p) && (!p.socialPost || p.socialPost.status === 'draft')) ?? null;
        if (!piece && !params.allowEmptyCalendarFallback) {
            return null; // Respect calendar_only strictly.
        }

        const loadBrand = this.deps.loadBrand ?? defaultLoadBrand;
        const brandRaw = await loadBrand(projectId, userId);
        let learnedArchetypeId = config.carousel.carouselTemplateId || config.carousel.designPresetId || null;
        if (!learnedArchetypeId && kind === 'carousel') {
            try {
                const { CarouselLearningService } = require('../creative/carousel-learning.service');
                const rec = await CarouselLearningService.getProjectRecommendations(db, userId, projectId);
                if (rec?.bestPick?.archetypeKey) {
                    learnedArchetypeId = rec.bestPick.archetypeKey;
                }
            } catch {
                // Keep neutral preset
            }
        }
        let customTpl: any = null;
        if (config.carousel.carouselTemplateId && typeof db.carouselTemplate?.findFirst === 'function') {
            customTpl = await db.carouselTemplate
                .findFirst({
                    where: { id: config.carousel.carouselTemplateId, userId, ...(projectId ? { projectId } : {}) },
                })
                .catch(() => null);
        }
        const tplTokens = customTpl?.designTokensJson && typeof customTpl.designTokensJson === 'object' ? customTpl.designTokensJson : null;
        const brandBase = applyDesignPreset(brandRaw, learnedArchetypeId || 'obsidian_blue');
        const brand = tplTokens
            ? {
                  ...brandBase,
                  colors: {
                      primary: tplTokens.textHex || '#18181B',
                      accent: tplTokens.accentHex || '#2563EB',
                      background: tplTokens.bgHex || '#FFFFFF',
                      text: tplTokens.textHex || '#18181B',
                  },
              }
            : brandBase;
        const getLlm = this.deps.getLlm ?? defaultGetLlm;

        // 3. Resolve content & (for carousels) compile deterministic 1080×1350 4:5 JPEG slides
        let title = String(piece?.headline || '').trim();
        let caption = '';
        let mediaUrls: string[] = [];

        if (kind === 'carousel') {
            let slides: Slide[] | null = piece ? extractSlidesFromPiece(piece, config.carousel.slideCount) : null;
            if (!slides) {
                const llm = await getLlm(userId);
                if (!llm) {
                    await this.notify(notifyUserId, {
                        projectId,
                        type: 'auto_post_failed',
                        title: 'Auto-Carousel skipped (no AI key)',
                        message: `Add slide copy to today's calendar piece or configure an AI provider key to auto-generate ${params.slotDateStr} ${params.slotTime}.`,
                        link: `/projects/${projectId}/auto-publish`,
                    });
                    return null;
                }
                const styleHint = config.carousel.designPrompt ? `\nVisual/Tone note: ${config.carousel.designPrompt}` : '';
                slides = await designCarousel(llm, {
                    brandContext: `${brand.promptContext}${styleHint}`,
                    headline: title || undefined,
                    brief: piece ? String(piece.visualAssetsBrief || piece.adCopyFull || piece.headline) : `Create an engaging, practical carousel post tailored to this brand for ${params.slotDateStr}.`,
                    caption: piece ? String(piece.adCopyFull || '') : undefined,
                    slideCount: config.carousel.slideCount,
                    useImages: false,
                    forbiddenWords: brand.forbiddenWords,
                    ctas: brand.standardCtas,
                });
                if (!title) title = slides[0]?.title || 'Automated Carousel';
            }

            const store = this.assetStore();
            if (!store) {
                throw new ContentAutomationError(503, 'STORAGE_UNAVAILABLE', 'No asset store registered for automated carousel rendering.');
            }
            const compiled = await compileCarousel({
                slides,
                brand,
                format: 'portrait', // 1080×1350 (4:5) — accepted safely across IG, FB, and LI.
                mode: 'carousel',
            });
            const jobKey = `social-media/auto-carousel/${userId}/${projectId}/${params.slotDateStr}_${crypto.randomUUID().slice(0, 8)}`;
            for (const r of compiled.slides) {
                const url = await store.put(`${jobKey}/slide-${String(r.index + 1).padStart(2, '0')}.jpg`, r.jpeg, 'image/jpeg');
                mediaUrls.push(url);
            }
            if (customTpl?.generatePdf !== false && compiled.slides.length > 0) {
                try {
                    const { buildMultiPagePdfFromJpegs } = require('../creative/carousel-compiler');
                    const pdfBuf = buildMultiPagePdfFromJpegs(compiled.slides.map((s: any) => s.jpeg), 1080, 1350);
                    if (pdfBuf.length > 0) {
                        const pdfUrl = await store.put(`${jobKey}/carousel.pdf`, pdfBuf, 'application/pdf');
                        (params as any)._carouselPdfUrl = pdfUrl;
                    }
                } catch {}
            }
            caption = piece
                ? formatTextCaption(piece.headline || title, piece.adCopyFull || '', piece.hashtagsResearched, piece.callToAction)
                : formatTextCaption(title, slides.slice(1).map((s) => `• ${s.title}`).join('\n'), '', slides[slides.length - 1]?.title);
        } else {
            if (piece) {
                title = String(piece.headline || 'Automated Text Post').trim();
                caption = formatTextCaption(title, String(piece.adCopyFull || ''), piece.hashtagsResearched, piece.callToAction);
            } else {
                const llm = await getLlm(userId);
                if (!llm) {
                    await this.notify(notifyUserId, {
                        projectId,
                        type: 'auto_post_failed',
                        title: 'Auto Text Post skipped (no AI key)',
                        message: `Add a text piece to today's calendar or configure an AI provider key to auto-generate ${params.slotDateStr} ${params.slotTime}.`,
                        link: `/projects/${projectId}/auto-publish`,
                    });
                    return null;
                }
                // Load project's textPost language directive (never reuse carousel directive on text posts!).
                let textLangDirective = '';
                try {
                    const { buildLanguageDirective, getProjectContentLanguages } = require('@workspace/ai');
                    const bv = db.brandVoiceProfile?.findFirst
                        ? await db.brandVoiceProfile.findFirst({ where: { projectId, userId } }).catch(() => null)
                        : null;
                    const textLang = getProjectContentLanguages(bv ?? {}).textPost;
                    textLangDirective = buildLanguageDirective(textLang, 'textPost');
                } catch (langErr: any) {
                    console.warn('[ContentAutomation] Failed to load textPost content language directive:', langErr?.message || langErr);
                }
                const baseBrandPrompt = brand.promptContext.split(/\n\n(?=(?:OUTPUT LANGUAGE|Write natively))/i)[0] || brand.promptContext;
                const prompt = [
                    baseBrandPrompt,
                    textLangDirective,
                    `Write ONE high-retention organic social media text post for LinkedIn & Facebook for ${params.slotDateStr}. Plain text only, short scannable paragraphs, strong hook, practical takeaway, end with a concise question CTA. No markdown headers or code blocks.`,
                ].filter(Boolean).join('\n\n');
                const raw = (await llm.generate(prompt, { maxTokens: 700 })) || '';
                caption = raw.trim().slice(0, 2900);
                if (!caption) return null;
                title = caption.split('\n')[0].slice(0, 90).trim() || 'Automated Text Post';
            }
        }

        // 4. Create SocialPost + platform variants (idempotent with automationSlotKey in metadata)
        const targetStatus = config.mode === 'auto_publish' ? 'scheduled' : 'draft';
        const accountIds = kind === 'carousel' ? config.carousel.accountIds : config.textPost.accountIds;
        const metadata = {
            source: 'content_automation',
            automationKind: kind,
            automationMode: config.mode,
            autoPosted: false,
            automationSlotKey: params.slotKey,
            automationRunAt: this.deps.now().toISOString(),
            designPresetId: kind === 'carousel' ? config.carousel.designPresetId : undefined,
            carouselTemplateId: kind === 'carousel' ? config.carousel.carouselTemplateId : undefined,
            carouselPdfUrl: kind === 'carousel' ? (params as any)._carouselPdfUrl || undefined : undefined,
        };

        const existingDraft = piece?.socialPost && piece.socialPost.status === 'draft' ? piece.socialPost : null;
        const post = existingDraft && typeof db.socialPost.update === 'function'
            ? await db.socialPost.update({
                where: { id: existingDraft.id },
                data: {
                    title: title.slice(0, 200),
                    content: caption,
                    mediaUrls,
                    thumbnailUrl: mediaUrls[0] || null,
                    mediaType: kind === 'carousel' ? 'carousel' : 'text',
                    status: targetStatus,
                    scheduledFor: params.scheduledFor,
                    metadata,
                },
            })
            : await db.socialPost.create({
                data: {
                    userId,
                    projectId,
                    calendarId: piece?.calendarId || null,
                    calendarPieceId: piece && !piece.socialPost ? piece.id : null,
                    createdById: notifyUserId || userId,
                    title: title.slice(0, 200),
                    content: caption,
                    mediaUrls,
                    thumbnailUrl: mediaUrls[0] || null,
                    mediaType: kind === 'carousel' ? 'carousel' : 'text',
                    status: targetStatus,
                    scheduledFor: params.scheduledFor,
                    metadata,
                },
            });
        if (existingDraft && typeof db.socialPostVariant?.deleteMany === 'function') {
            await db.socialPostVariant.deleteMany({ where: { postId: post.id } }).catch(() => null);
        }

        for (const platform of allowedPlatforms) {
            await db.socialPostVariant.create({
                data: {
                    postId: post.id,
                    platform,
                    socialAccountId: accountIds[platform] || null,
                    customContent: caption,
                    customMediaUrls: mediaUrls,
                    platformMeta: {
                        format: kind === 'carousel' ? 'carousel' : 'text',
                        automationSlotKey: params.slotKey,
                    },
                },
            });
        }

        if (config.notifyOnAutoPost) {
            const label = kind === 'carousel' ? 'Carousel' : 'Text Post';
            const platList = allowedPlatforms.map((p) => p[0].toUpperCase() + p.slice(1)).join(', ');
            await this.notify(notifyUserId, {
                projectId,
                type: targetStatus === 'scheduled' ? 'auto_post_scheduled' : 'auto_post_ready',
                title: targetStatus === 'scheduled'
                    ? `Auto-${label} scheduled (${params.slotTime})`
                    : `Auto-${label} draft ready to review`,
                message: targetStatus === 'scheduled'
                    ? `"${title}" is prepared for ${platList}. Tap to preview or cancel before ${params.slotTime}.`
                    : `"${title}" was generated for ${platList}. Review and publish when ready.`,
                link: `/posts/${post.id}`,
            });
        }

        return { post, mediaUrls, pieceId: piece?.id ?? null };
    }
}
