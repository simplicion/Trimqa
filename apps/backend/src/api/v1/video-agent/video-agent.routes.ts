import { Router, Response } from 'express';
import crypto from 'crypto';
import fs from 'fs';
import os from 'os';
import path from 'path';
import multer from 'multer';
import { prisma, getOrSetCacheJson, getSharedCacheAdapter } from '@workspace/db';
import { AuthenticatedRequest } from '../../../middleware/auth';
import { redis } from '../../../config/redis';
import {
    abortR2MultipartUpload,
    completeR2MultipartUpload,
    createR2PresignedGetUrl,
    createR2PresignedPartUrl,
    createR2PresignedPutUrl,
    getR2ObjectStream,
    getR2PublicUrl,
    initR2MultipartUpload,
    isR2Configured,
    streamFileToR2,
} from '../../../services/storage/r2-storage';
import { isVaultConfigured } from './video-agent-vault';
import { FREE_BYOK_GATEWAY_PRESETS } from './video-agent-gateways';
import { resolveHttpProjectScope } from '../social-media/route-errors';
import {
    assertRequestPlanFeature,
    countRenderFamilyRevisions,
    detectExplicit3dRequest,
    extractMaxAssetDurationSec,
    getRequestEntitlements,
    releaseVideoRenderQuotaOnSetupFailure,
    requirePlanFeature,
    reserveVideoRenderQuota,
} from '../../../middleware/plan-feature-guard';
import { hasPlanFeature, PlanFeatureLockedError } from '@workspace/social-media';
import {
    ATTACHMENT_LIMITS,
    ALLOWED_VOICE_IDS,
    VOICE_CATALOG,
    applyRecreateReferenceIntent,
    classifyAndValidateUpload,
} from './video-agent-guard';
import {
    VideoAgentError,
    batchDeleteUserRenderItems,
    cancelUserRenderJob,
    completeAgentAuthSession,
    connectAgentApiKey,
    connectFreeTierAgent,
    createRenderJob,
    deleteUserJobCheckpoint,
    deleteUserRenderJob,
    disconnectAgentProvider,
    getAgentAuthSessionStatus,
    getJobVersionHistory,
    getUserRenderJob,
    generateSocialCopyForJob,
    listUserAgentAccounts,
    listUserRenderJobs,
    normalizeProvider,
    notifyJobOutcome,
    resumeRenderJob,
    reviseRenderJob,
    setDefaultAgentProvider,
    startAgentAuthSession,
} from './video-agent.service';
import {
    createCustomVideoSkill,
    deleteCustomVideoSkill,
    listUserVideoSkills,
    resolveSkillsForJob,
    updateCustomVideoSkill,
} from './video-agent-skills.service';
import {
    listUserCharacters,
    startCharacterPreviewSession,
    getCharacterPreviewSession,
    createUserCharacter,
    updateUserCharacter,
    deleteUserCharacter,
    resolveCharacterForJob,
} from './video-agent-characters.service';
import { curateMediaForRenderJob } from './video-agent-stock-curator';
import { buildDeterministicToolPlan, decideToolsForVideoJob } from './video-agent-tool-decider';
import {
    createUserEditingStyle,
    deleteUserEditingStyle,
    listUserEditingStyles,
    resolveEditingStyleForJob,
    setDefaultTemplate,
    updateUserEditingStyle,
} from './video-agent-styles.service';
import { SANDBOX_TOOL_CAPABILITIES } from './video-agent-skills-catalog';
import {
    approveDelayedAutomation,
    disableCalendarAi2dBatch,
    listCalendarAi2dAutomations,
    retryCalendarAutomation,
    scheduleCalendarAi2dBatch,
    triggerCalendarAutomationNow,
} from './video-agent-calendar.service';

const router = Router();
const WORKER_HEALTH_KEY = 'trimqa:video_agent:worker_health';
let memoryWorkerHealth: Record<string, unknown> | null = null;

async function readWorkerHealth(): Promise<Record<string, unknown> | null> {
    try {
        if (redis && redis.status === 'ready') {
            const raw = await redis.get(WORKER_HEALTH_KEY);
            if (raw) return JSON.parse(raw);
        }
    } catch {
        // Fallback to memory
    }
    return memoryWorkerHealth;
}

// ─── Automated Server Resource & Worker Health Pipeline ───────────────────────

router.get('/system-health', async (_req: AuthenticatedRequest, res: Response) => {
    try {
        const worker = await readWorkerHealth();
        const r2Configured = isR2Configured();
        const vaultConfigured = isVaultConfigured();
        const workerOnline = Boolean(
            worker &&
                typeof worker.checkedAt === 'string' &&
                Date.now() - new Date(worker.checkedAt).getTime() < 180_000
        );
        return res.json({
            success: true,
            apiReady: r2Configured && vaultConfigured,
            r2Configured,
            vaultConfigured,
            workerOnline,
            worker: worker || { status: 'offline', issues: ['Render worker has not reported a heartbeat yet'] },
        });
    } catch (err) {
        return handleError(res, err);
    }
});

function requireUser(req: AuthenticatedRequest): string {
    const userId = req.user?.id;
    if (!userId) {
        throw new VideoAgentError(401, 'AUTH_REQUIRED', 'Authentication required.');
    }
    return String(userId);
}

function handleError(res: Response, err: any) {
    const status = Number(err?.statusCode || err?.status || 500);
    const code = err?.code || 'INTERNAL_ERROR';
    const message = status >= 500 ? (err?.message || 'Unexpected video agent error.') : err?.message;
    if (status >= 500) {
        console.error('[video-agent]', err);
    }
    return res.status(status).json({
        success: false,
        code,
        error: message,
        message,
        ...(err?.feature ? { feature: err.feature } : {}),
        ...(err?.currentPlanId ? { currentPlanId: err.currentPlanId } : {}),
        ...(err?.requiredPlanId ? { requiredPlanId: err.requiredPlanId } : {}),
        ...(err?.requiredPriceInr !== undefined ? { requiredPriceInr: err.requiredPriceInr } : {}),
        ...(String(code).startsWith('PLAN_') ? { upgradeRequired: true } : {}),
        ...(err?.details && typeof err.details === 'object' ? { details: err.details } : {}),
    });
}

// ─── Agent Accounts (Strictly scoped to req.user.id) ──────────────────────────

router.get('/gateways', async (_req: AuthenticatedRequest, res: Response) => {
    return res.json({ success: true, gateways: FREE_BYOK_GATEWAY_PRESETS });
});

router.get('/accounts', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const projectId = (await resolveHttpProjectScope(req, userId, { requiredIfUserHasProjects: true })) ?? undefined;
        const data = await listUserAgentAccounts(userId, projectId);
        return res.json({ success: true, ...data });
    } catch (err) {
        return handleError(res, err);
    }
});

router.post('/accounts/:provider/auth/start', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const provider = normalizeProvider(req.params.provider);
        const projectId = (req.body?.projectId ?? req.query.projectId)
            ? String(req.body?.projectId ?? req.query.projectId)
            : undefined;
        const session = await startAgentAuthSession({ userId, provider, projectId });
        return res.status(201).json({ success: true, ...session });
    } catch (err) {
        return handleError(res, err);
    }
});

router.post('/accounts/:provider/auth/complete', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const provider = normalizeProvider(req.params.provider);
        const { sessionId, authCode, sessionBundle, accountLabel, tokenExpiresAt, projectId } = req.body || {};
        if (!sessionId) {
            throw new VideoAgentError(400, 'SESSION_ID_REQUIRED', 'sessionId is required.');
        }
        const account = await completeAgentAuthSession({
            userId,
            provider,
            sessionId: String(sessionId),
            projectId: projectId ? String(projectId) : undefined,
            authCode: authCode ? String(authCode) : undefined,
            sessionBundle: sessionBundle && typeof sessionBundle === 'object' ? sessionBundle : undefined,
            accountLabel: accountLabel ? String(accountLabel) : undefined,
            tokenExpiresAt: tokenExpiresAt ? String(tokenExpiresAt) : undefined,
        });
        return res.json({ success: true, account });
    } catch (err) {
        return handleError(res, err);
    }
});

router.get('/auth-sessions/:sessionId/status', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const provider = req.query.provider ? normalizeProvider(String(req.query.provider)) : undefined;
        const projectId = req.query.projectId ? String(req.query.projectId) : undefined;
        const status = await getAgentAuthSessionStatus({
            userId,
            provider,
            sessionId: String(req.params.sessionId || ''),
            projectId,
        });
        return res.json({ success: true, ...status });
    } catch (err) {
        return handleError(res, err);
    }
});

router.get('/accounts/:provider/auth/:sessionId/status', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const provider = normalizeProvider(req.params.provider);
        const projectId = req.query.projectId ? String(req.query.projectId) : undefined;
        const status = await getAgentAuthSessionStatus({
            userId,
            provider,
            sessionId: String(req.params.sessionId || ''),
            projectId,
        });
        return res.json({ success: true, ...status });
    } catch (err) {
        return handleError(res, err);
    }
});

router.post('/accounts/:provider/free-tier', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const provider = normalizeProvider(req.params.provider);
        const { accountLabel, projectId } = req.body || {};
        const account = await connectFreeTierAgent({
            userId,
            provider,
            projectId: projectId ? String(projectId) : undefined,
            accountLabel: accountLabel ? String(accountLabel) : undefined,
        });
        return res.json({ success: true, account });
    } catch (err) {
        return handleError(res, err);
    }
});

router.post('/accounts/:provider/api-key', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const provider = normalizeProvider(req.params.provider);
        const { apiKey, accountLabel, projectId, gatewayId, baseUrl, model, accountId, email, verify } = req.body || {};
        const verifyLive =
            verify === false ? false : process.env.NODE_ENV !== 'test' || verify === true;
        const account = await connectAgentApiKey({
            userId,
            provider,
            projectId: projectId ? String(projectId) : undefined,
            apiKey: String(apiKey || ''),
            accountLabel: accountLabel ? String(accountLabel) : undefined,
            gatewayId: gatewayId ? String(gatewayId) : undefined,
            baseUrl: baseUrl ? String(baseUrl) : undefined,
            model: model ? String(model) : undefined,
            accountId: accountId ? String(accountId) : undefined,
            email: email ? String(email) : undefined,
            verifyLive,
        });
        return res.json({ success: true, account, message: 'Connected and running' });
    } catch (err) {
        return handleError(res, err);
    }
});

router.patch('/accounts/:provider/default', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const provider = normalizeProvider(req.params.provider);
        const projectId = (req.body?.projectId ?? req.query.projectId)
            ? String(req.body?.projectId ?? req.query.projectId)
            : undefined;
        const account = await setDefaultAgentProvider({ userId, provider, projectId });
        return res.json({ success: true, account });
    } catch (err) {
        return handleError(res, err);
    }
});

router.delete('/accounts/:provider', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const provider = normalizeProvider(req.params.provider);
        const projectId = (req.query.projectId ?? req.body?.projectId)
            ? String(req.query.projectId ?? req.body?.projectId)
            : undefined;
        const account = await disconnectAgentProvider({ userId, provider, projectId });
        return res.json({ success: true, account });
    } catch (err) {
        return handleError(res, err);
    }
});

// ─── Skills Library (Built-in Base + Extracted + Private Project Custom Skills) ──

router.get('/skills', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const data = await listUserVideoSkills({
            userId,
            projectId: req.query.projectId ? String(req.query.projectId) : undefined,
            search: req.query.search ? String(req.query.search) : undefined,
            category: req.query.category ? String(req.query.category) : undefined,
        });
        return res.json({ success: true, ...data });
    } catch (err) {
        return handleError(res, err);
    }
});

router.post('/skills', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const { name, description, instructionsMd, category, tags, projectId } = req.body || {};
        const skill = await createCustomVideoSkill({
            userId,
            projectId: projectId ? String(projectId) : undefined,
            name: String(name || ''),
            description: String(description || ''),
            instructionsMd: String(instructionsMd || ''),
            category: category ? String(category) : undefined,
            tags: Array.isArray(tags) ? tags.map(String) : undefined,
        });
        return res.status(201).json({ success: true, skill });
    } catch (err) {
        return handleError(res, err);
    }
});

router.patch('/skills/:id', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const { name, description, instructionsMd, tags, projectId } = req.body || {};
        const skill = await updateCustomVideoSkill({
            userId,
            skillId: String(req.params.id),
            projectId: (projectId ?? req.query.projectId) ? String(projectId ?? req.query.projectId) : undefined,
            name: name !== undefined ? String(name) : undefined,
            description: description !== undefined ? String(description) : undefined,
            instructionsMd: instructionsMd !== undefined ? String(instructionsMd) : undefined,
            tags: Array.isArray(tags) ? tags.map(String) : undefined,
        });
        return res.json({ success: true, skill });
    } catch (err) {
        return handleError(res, err);
    }
});

router.delete('/skills/:id', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const projectId = (req.query.projectId ?? req.body?.projectId)
            ? String(req.query.projectId ?? req.body?.projectId)
            : undefined;
        const out = await deleteCustomVideoSkill({ userId, skillId: String(req.params.id), projectId });
        return res.json({ success: true, ...out });
    } catch (err) {
        return handleError(res, err);
    }
});

// ─── Unified Video Templates (Official Reel Showcase + Custom Templates) ───────

function extractTemplateMutationPayload(body: Record<string, any>) {
    return {
        ...(body.name !== undefined ? { name: String(body.name) } : {}),
        ...(body.description !== undefined ? { description: body.description ? String(body.description) : null } : {}),
        ...(body.guidelinesPrompt !== undefined ? { guidelinesPrompt: String(body.guidelinesPrompt) } : {}),
        ...(body.colorGuidelines !== undefined
            ? { colorGuidelines: body.colorGuidelines ? String(body.colorGuidelines) : null }
            : {}),
        ...(body.renderMode !== undefined ? { renderMode: String(body.renderMode) } : {}),
        ...(body.referenceAssets !== undefined
            ? { referenceAssets: Array.isArray(body.referenceAssets) ? body.referenceAssets : [] }
            : {}),
        ...(body.defaultSkillIds !== undefined
            ? { defaultSkillIds: Array.isArray(body.defaultSkillIds) ? body.defaultSkillIds.map(String) : [] }
            : {}),
        ...(body.linkedCharacterId !== undefined
            ? { linkedCharacterId: body.linkedCharacterId ? String(body.linkedCharacterId) : null }
            : {}),
        ...(body.useBrandIdentity !== undefined ? { useBrandIdentity: Boolean(body.useBrandIdentity) } : {}),
        ...(body.preferredAspectRatio !== undefined
            ? { preferredAspectRatio: body.preferredAspectRatio ? String(body.preferredAspectRatio) : null }
            : {}),
        ...(body.preferredDurationSec !== undefined
            ? {
                  preferredDurationSec:
                      body.preferredDurationSec === null || body.preferredDurationSec === ''
                          ? null
                          : Number(body.preferredDurationSec),
              }
            : {}),
        ...(body.preferredVoiceMode !== undefined
            ? { preferredVoiceMode: body.preferredVoiceMode ? String(body.preferredVoiceMode) : null }
            : {}),
        ...(body.preferredVoiceId !== undefined
            ? { preferredVoiceId: body.preferredVoiceId ? String(body.preferredVoiceId) : null }
            : {}),
        ...(body.preferredVoiceStyle !== undefined
            ? { preferredVoiceStyle: body.preferredVoiceStyle ? String(body.preferredVoiceStyle) : null }
            : {}),
        ...(body.upscaleQuality !== undefined ? { upscaleQuality: String(body.upscaleQuality) } : {}),
        ...(body.enhanceMedia !== undefined ? { enhanceMedia: Boolean(body.enhanceMedia) } : {}),
        ...(body.denoiseVoice !== undefined ? { denoiseVoice: Boolean(body.denoiseVoice) } : {}),
        ...(body.enhanceBeauty !== undefined ? { enhanceBeauty: Boolean(body.enhanceBeauty) } : {}),
        ...(body.stabilizeVolume !== undefined ? { stabilizeVolume: Boolean(body.stabilizeVolume) } : {}),
        ...(body.stabilizeVideo !== undefined ? { stabilizeVideo: Boolean(body.stabilizeVideo) } : {}),
        ...(body.useStockImages !== undefined ? { useStockImages: Boolean(body.useStockImages) } : {}),
        ...(body.useBackgroundMusic !== undefined ? { useBackgroundMusic: Boolean(body.useBackgroundMusic) } : {}),
        ...(body.useSoundEffects !== undefined ? { useSoundEffects: Boolean(body.useSoundEffects) } : {}),
        ...(body.useVideoEffects !== undefined ? { useVideoEffects: Boolean(body.useVideoEffects) } : {}),
        ...(body.toolOverridesJson !== undefined && body.toolOverridesJson && typeof body.toolOverridesJson === 'object'
            ? { toolOverridesJson: body.toolOverridesJson as Record<string, unknown> }
            : {}),
        ...(body.isDefault !== undefined ? { isDefault: Boolean(body.isDefault) } : {}),
    };
}

router.get('/tools', async (_req: AuthenticatedRequest, res: Response) => {
    return res.json({ success: true, tools: SANDBOX_TOOL_CAPABILITIES });
});

router.get(['/templates', '/styles'], async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const includeOfficial = req.query.includeOfficial !== 'false' && !String(req.path).endsWith('/styles');
        const styles = await listUserEditingStyles({
            userId,
            projectId: req.query.projectId ? String(req.query.projectId) : undefined,
            search: req.query.search ? String(req.query.search) : undefined,
            includeOfficial,
        });
        return res.json({ success: true, templates: styles, styles });
    } catch (err) {
        return handleError(res, err);
    }
});

router.post(['/templates', '/styles'], async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const body = req.body || {};
        const payload = extractTemplateMutationPayload(body);
        const ent = await getRequestEntitlements(req);
        if (ent) {
            if (payload.renderMode === '3d') {
                await assertRequestPlanFeature(req, 'video_3d');
            }
            if (
                payload.preferredDurationSec != null &&
                Number.isFinite(Number(payload.preferredDurationSec)) &&
                Number(payload.preferredDurationSec) > ent.maxVideoDurationSec
            ) {
                throw new PlanFeatureLockedError({
                    code: 'PLAN_DURATION_EXCEEDED',
                    feature: 'video_duration',
                    currentPlanId: ent.planId,
                    requiredPlanId: ent.planId === 'starter_500' || ent.planId === 'trial' ? 'creator_1000' : 'pro_1500',
                    message: `Max video duration on ${ent.planName} is ${ent.maxVideoDurationSec}s. Upgrade to Creator for longer templates.`,
                });
            }
        }
        const style = await createUserEditingStyle({
            userId,
            projectId: body.projectId ? String(body.projectId) : undefined,
            name: String(body.name || ''),
            guidelinesPrompt: String(body.guidelinesPrompt || ''),
            ...payload,
        });
        return res.status(201).json({ success: true, template: style, style });
    } catch (err) {
        return handleError(res, err);
    }
});

router.patch(['/templates/:id', '/styles/:id'], async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const body = req.body || {};
        const payload = extractTemplateMutationPayload(body);
        const ent = await getRequestEntitlements(req);
        if (ent) {
            if (payload.renderMode === '3d') {
                await assertRequestPlanFeature(req, 'video_3d');
            }
            if (
                payload.preferredDurationSec != null &&
                Number.isFinite(Number(payload.preferredDurationSec)) &&
                Number(payload.preferredDurationSec) > ent.maxVideoDurationSec
            ) {
                throw new PlanFeatureLockedError({
                    code: 'PLAN_DURATION_EXCEEDED',
                    feature: 'video_duration',
                    currentPlanId: ent.planId,
                    requiredPlanId: ent.planId === 'starter_500' || ent.planId === 'trial' ? 'creator_1000' : 'pro_1500',
                    message: `Max video duration on ${ent.planName} is ${ent.maxVideoDurationSec}s. Upgrade to Creator for longer templates.`,
                });
            }
        }
        const style = await updateUserEditingStyle({
            userId,
            styleId: String(req.params.id),
            projectId: (body.projectId ?? req.query.projectId) ? String(body.projectId ?? req.query.projectId) : undefined,
            ...payload,
        });
        return res.json({ success: true, template: style, style });
    } catch (err) {
        return handleError(res, err);
    }
});

router.post(['/templates/:id/set-default', '/styles/:id/set-default'], async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const projectId = (req.body?.projectId ?? req.query.projectId)
            ? String(req.body?.projectId ?? req.query.projectId)
            : undefined;
        const tplId = String(req.params.id);
        const resolved = await resolveEditingStyleForJob({ userId, styleId: tplId, projectId }).catch(() => null);
        if (resolved?.renderMode === '3d') {
            await assertRequestPlanFeature(req, 'video_3d');
        }
        const template = await setDefaultTemplate({
            userId,
            templateId: tplId,
            projectId,
        });
        return res.json({ success: true, template, style: template });
    } catch (err) {
        return handleError(res, err);
    }
});

router.delete(['/templates/:id', '/styles/:id'], async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const projectId = (req.query.projectId ?? req.body?.projectId)
            ? String(req.query.projectId ?? req.body?.projectId)
            : undefined;
        const out = await deleteUserEditingStyle({ userId, styleId: String(req.params.id), projectId });
        return res.json({ success: true, ...out });
    } catch (err) {
        return handleError(res, err);
    }
});

// ─── Content Calendar Multi-Date AI 2D Auto-Pilot ────────────────────────────

router.get('/calendar-automation/:calendarId', requirePlanFeature('auto_post'), async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const data = await listCalendarAi2dAutomations({
            userId,
            calendarId: String(req.params.calendarId),
        });
        return res.json({ success: true, ...data });
    } catch (err) {
        return handleError(res, err);
    }
});

router.post('/calendar-automation/batch', requirePlanFeature('auto_post'), async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const body = req.body || {};
        const ent = await getRequestEntitlements(req);
        if (ent) {
            const prodCfg = body.productionConfig && typeof body.productionConfig === 'object' ? body.productionConfig : {};
            const styleIdStr = body.styleId ? String(body.styleId) : '';
            const resolvedTpl = styleIdStr
                ? await resolveEditingStyleForJob({ userId, styleId: styleIdStr }).catch(() => null)
                : null;
            const effectiveRm = String(resolvedTpl?.renderMode || prodCfg.renderMode || '2d').toLowerCase();
            if (effectiveRm === '3d' || prodCfg.studioType === '3d') {
                await assertRequestPlanFeature(req, 'video_3d');
            }
            if (body.durationSec !== undefined && Number(body.durationSec) > ent.maxVideoDurationSec) {
                throw new PlanFeatureLockedError({
                    code: 'PLAN_DURATION_EXCEEDED',
                    feature: 'video_duration',
                    currentPlanId: ent.planId,
                    requiredPlanId: ent.planId === 'starter_500' || ent.planId === 'trial' ? 'creator_1000' : 'pro_1500',
                    message: `Max video duration on ${ent.planName} is ${ent.maxVideoDurationSec}s.`,
                });
            }
        }
        const out = await scheduleCalendarAi2dBatch({
            userId,
            calendarId: String(body.calendarId || ''),
            calendarPieceIds: Array.isArray(body.calendarPieceIds) ? body.calendarPieceIds.map(String) : [],
            provider: body.provider ? normalizeProvider(String(body.provider)) : undefined,
            styleId: body.styleId ? String(body.styleId) : null,
            carouselTemplateId: body.carouselTemplateId
                ? String(body.carouselTemplateId)
                : body.productionConfig?.carouselTemplateId
                ? String(body.productionConfig.carouselTemplateId)
                : null,
            skillIds: Array.isArray(body.skillIds) ? body.skillIds.map(String) : [],
            voiceMode: body.voiceMode ? String(body.voiceMode) : undefined,
            voiceId: body.voiceId ? String(body.voiceId) : undefined,
            aspectRatio: body.aspectRatio ? String(body.aspectRatio) : undefined,
            durationSec: body.durationSec !== undefined ? Number(body.durationSec) : undefined,
            postingTime: String(body.postingTime || '18:00'),
            timezone: body.timezone ? String(body.timezone) : undefined,
            leadMinutes: body.leadMinutes !== undefined ? Number(body.leadMinutes) : undefined,
            socialAccountIds: Array.isArray(body.socialAccountIds) ? body.socialAccountIds.map(String) : [],
            productionConfig:
                body.productionConfig && typeof body.productionConfig === 'object' ? body.productionConfig : {},
            delayedPolicy:
                body.delayedPolicy === 'notify_hold' ? 'notify_hold' : 'auto_publish_when_ready',
        });
        return res.status(201).json({ success: true, ...out });
    } catch (err) {
        return handleError(res, err);
    }
});

router.delete('/calendar-automation/:calendarId/pieces', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const body = req.body || {};
        const pieceIds = Array.isArray(body.calendarPieceIds) ? body.calendarPieceIds.map(String) : [];
        const out = await disableCalendarAi2dBatch({
            userId,
            calendarId: String(req.params.calendarId),
            calendarPieceIds: pieceIds,
        });
        return res.json({ success: true, ...out });
    } catch (err) {
        return handleError(res, err);
    }
});

router.post('/calendar-automation/:id/trigger-now', requirePlanFeature('auto_post'), async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const out = await triggerCalendarAutomationNow({
            userId,
            automationId: String(req.params.id),
        });
        return res.status(201).json({ success: true, ...out });
    } catch (err) {
        return handleError(res, err);
    }
});

router.post('/calendar-automation/:id/retry', requirePlanFeature('auto_post'), async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const out = await retryCalendarAutomation({
            userId,
            automationId: String(req.params.id),
        });
        return res.status(200).json({ success: true, ...out });
    } catch (err) {
        return handleError(res, err);
    }
});

router.post('/calendar-automation/:id/publish-delayed', requirePlanFeature('auto_post'), async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const out = await approveDelayedAutomation({
            userId,
            automationId: String(req.params.id),
        });
        return res.json({ success: true, ...out });
    } catch (err) {
        return handleError(res, err);
    }
});

const upload = multer({
    dest: path.join(os.tmpdir(), 'trimqa-video-agent-uploads'),
    limits: { fileSize: ATTACHMENT_LIMITS.video.maxBytes },
});

// ─── Private Per-User Media Attachment Upload (Video / Image / Audio) ─────────

router.get('/upload-limits', async (req: AuthenticatedRequest, res: Response) => {
    const ent = await getRequestEntitlements(req).catch(() => null);
    return res.json({
        success: true,
        maxDurationSec: ent?.maxVideoDurationSec ?? 180,
        maxTotalMb: 1024,
        planId: ent?.planId ?? null,
        maxVideosPerMonth: ent?.maxVideosPerMonth ?? null,
        videosUsed: ent?.usage.videosCreatedCount ?? 0,
        videosRemaining: ent ? Math.max(0, ent.maxVideosPerMonth - ent.usage.videosCreatedCount) : null,
        maxRevisionsPerVideo: ent?.maxRevisionsPerVideo ?? 3,
        limits: {
            video: { maxFiles: ATTACHMENT_LIMITS.video.maxFiles, maxMb: 500, maxTotalMb: 1024 },
            image: { maxFiles: ATTACHMENT_LIMITS.image.maxFiles, maxMb: 2 },
            audio: { maxFiles: ATTACHMENT_LIMITS.audio.maxFiles, maxMb: 10 },
        },
        voices: VOICE_CATALOG.map((v) => ({ id: v.id, label: v.label, engine: v.engine })),
    });
});

router.post('/uploads/presign', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        if (!isR2Configured()) {
            throw new VideoAgentError(503, 'STORAGE_UNAVAILABLE', 'File upload storage is temporarily unavailable.');
        }
        const filename = String(req.body?.filename || '').trim();
        const mimeType = String(req.body?.mimeType || 'application/octet-stream').trim();
        const sizeBytes = Number(req.body?.sizeBytes || 0);

        const { category, safeFilename } = classifyAndValidateUpload({
            filename,
            mimeType,
            sizeBytes,
        });

        const uploadId = crypto.randomUUID();
        const r2Key = `video-agent-uploads/${userId}/${uploadId}/${safeFilename}`;
        const presigned = createR2PresignedPutUrl(r2Key, 1800);

        return res.status(201).json({
            success: true,
            method: 'PUT',
            uploadUrl: presigned.uploadUrl,
            headers: {
                'Content-Type': mimeType || 'application/octet-stream',
            },
            asset: {
                key: presigned.key,
                url: presigned.publicUrl,
                category,
                filename: safeFilename,
                mimeType: mimeType || 'application/octet-stream',
                sizeBytes,
            },
        });
    } catch (err) {
        return handleError(res, err);
    }
});

const MULTIPART_CHUNK_BYTES = 16 * 1024 * 1024; // 16 MB S3/R2 chunks (>= 5 MB minimum)

router.post('/uploads/multipart/start', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        if (!isR2Configured()) {
            throw new VideoAgentError(503, 'STORAGE_UNAVAILABLE', 'File upload storage is temporarily unavailable.');
        }
        const filename = String(req.body?.filename || '').trim();
        const mimeType = String(req.body?.mimeType || 'application/octet-stream').trim();
        const sizeBytes = Number(req.body?.sizeBytes || 0);
        const requestedChunk = Number(req.body?.partSizeBytes || MULTIPART_CHUNK_BYTES);
        const partSizeBytes = Math.min(
            64 * 1024 * 1024,
            Math.max(5 * 1024 * 1024, Number.isFinite(requestedChunk) ? Math.round(requestedChunk) : MULTIPART_CHUNK_BYTES)
        );

        const { category, safeFilename } = classifyAndValidateUpload({
            filename,
            mimeType,
            sizeBytes,
        });

        const partCount = Math.max(1, Math.ceil(sizeBytes / partSizeBytes));
        const uploadIdUuid = crypto.randomUUID();
        const r2Key = `video-agent-uploads/${userId}/${uploadIdUuid}/${safeFilename}`;
        const init = await initR2MultipartUpload(r2Key, mimeType);
        const parts = Array.from({ length: partCount }, (_, idx) =>
            createR2PresignedPartUrl(init.key, init.uploadId, idx + 1, 3600)
        );

        return res.status(201).json({
            success: true,
            key: init.key,
            uploadId: init.uploadId,
            partSizeBytes,
            parts,
            asset: {
                key: init.key,
                url: init.publicUrl,
                category,
                filename: safeFilename,
                mimeType: mimeType || 'application/octet-stream',
                sizeBytes,
            },
        });
    } catch (err) {
        return handleError(res, err);
    }
});

router.post('/uploads/multipart/complete', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        if (!isR2Configured()) {
            throw new VideoAgentError(503, 'STORAGE_UNAVAILABLE', 'File upload storage is temporarily unavailable.');
        }
        const key = String(req.body?.key || '').trim();
        const uploadId = String(req.body?.uploadId || '').trim();
        const expectedPrefix = `video-agent-uploads/${userId}/`;
        if (!key.startsWith(expectedPrefix) || key.includes('..') || !uploadId) {
            throw new VideoAgentError(403, 'ATTACHMENT_OWNERSHIP_DENIED', 'Invalid multipart upload key or uploadId.');
        }
        const rawParts = Array.isArray(req.body?.parts) ? (req.body.parts as Array<{ partNumber?: unknown; etag?: unknown }>) : [];
        const parts = rawParts
            .map((p) => ({
                partNumber: Number(p?.partNumber || 0),
                etag: String(p?.etag || '').trim(),
            }))
            .filter((p) => Number.isFinite(p.partNumber) && p.partNumber >= 1 && p.etag.length > 0);
        if (parts.length === 0) {
            throw new VideoAgentError(400, 'INVALID_PARTS', 'Completed multipart upload parts are required.');
        }
        const out = await completeR2MultipartUpload(key, uploadId, parts);
        return res.json({
            success: true,
            key: out.key,
            url: out.publicUrl,
        });
    } catch (err) {
        return handleError(res, err);
    }
});

router.post('/uploads/multipart/abort', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        if (!isR2Configured()) {
            return res.json({ success: true });
        }
        const key = String(req.body?.key || '').trim();
        const uploadId = String(req.body?.uploadId || '').trim();
        const expectedPrefix = `video-agent-uploads/${userId}/`;
        if (!key.startsWith(expectedPrefix) || key.includes('..') || !uploadId) {
            throw new VideoAgentError(403, 'ATTACHMENT_OWNERSHIP_DENIED', 'Invalid multipart upload key or uploadId.');
        }
        await abortR2MultipartUpload(key, uploadId);
        return res.json({ success: true });
    } catch (err) {
        return handleError(res, err);
    }
});

router.post('/uploads', upload.single('file'), async (req: AuthenticatedRequest, res: Response) => {
    const tempPath = req.file?.path;
    try {
        const userId = requireUser(req);
        if (!req.file) {
            throw new VideoAgentError(400, 'FILE_REQUIRED', 'Please attach a file.');
        }
        if (!isR2Configured()) {
            throw new VideoAgentError(503, 'STORAGE_UNAVAILABLE', 'File upload storage is temporarily unavailable.');
        }

        const { category, safeFilename } = classifyAndValidateUpload({
            filename: req.file.originalname,
            mimeType: req.file.mimetype,
            sizeBytes: req.file.size,
        });

        const uploadId = crypto.randomUUID();
        const r2Key = `video-agent-uploads/${userId}/${uploadId}/${safeFilename}`;
        const url = await streamFileToR2(req.file.path, r2Key, req.file.mimetype || 'application/octet-stream');

        return res.status(201).json({
            success: true,
            asset: {
                key: r2Key,
                url: url || getR2PublicUrl(r2Key),
                category,
                filename: safeFilename,
                mimeType: req.file.mimetype,
                sizeBytes: req.file.size,
            },
        });
    } catch (err) {
        return handleError(res, err);
    } finally {
        if (tempPath) {
            await fs.promises.rm(tempPath, { force: true }).catch(() => {});
        }
    }
});

async function enrichRenderInstructions(params: {
    userId: string;
    projectId?: string;
    prompt: string;
    rawInstructions?: Record<string, any>;
    sourceAssets?: unknown[];
    sourceAssetUrls?: unknown[];
    styleId?: string | null;
    skillIds?: unknown[];
    speakingCharacterId?: string | null;
    allow3D?: boolean;
}): Promise<{ styleId: string | null; instructions: Record<string, any> }> {
    const rawIns =
        params.rawInstructions && typeof params.rawInstructions === 'object'
            ? { ...params.rawInstructions }
            : {};

    const resolvedStyleId =
        params.styleId === null
            ? null
            : (params.styleId ?? (rawIns.templateId ? String(rawIns.templateId) : rawIns.styleId ? String(rawIns.styleId) : null));
    let editingStyle: Awaited<ReturnType<typeof resolveEditingStyleForJob>> | null = null;
    if (resolvedStyleId) {
        editingStyle = await resolveEditingStyleForJob({
            userId: params.userId,
            styleId: String(resolvedStyleId),
            projectId: params.projectId,
        });
    }

    const effectiveAssets = Array.isArray(params.sourceAssets)
        ? params.sourceAssets
        : Array.isArray(rawIns.sourceAssets)
          ? rawIns.sourceAssets
          : undefined;

    Object.assign(rawIns, applyRecreateReferenceIntent(params.prompt || '', rawIns, effectiveAssets));

    // Normalize UI 'audio' alias -> 'voice' internally
    const rawInputModeStr = String(rawIns.inputMode || '').toLowerCase().trim();
    const effectiveInputMode =
        (rawInputModeStr === 'audio' ? 'voice' : rawInputModeStr) ||
        (Array.isArray(effectiveAssets) &&
        effectiveAssets.some((a: any) => String(a?.category || '').toLowerCase() === 'video')
            ? 'video'
            : 'script');

    // Inherit unified Template settings cleanly when not overridden by request
    const renderMode: 'normal' | '2d' | '3d' =
        rawIns.renderMode === 'normal' || rawIns.renderMode === '2d' || rawIns.renderMode === '3d'
            ? rawIns.renderMode
            : editingStyle?.renderMode ||
              (String(rawIns.studioType || rawIns.stylePreset || '') === '3d_studio' ? '3d' : '2d');
    rawIns.renderMode = renderMode;

    if (editingStyle) {
        if (rawIns.useBrandIdentity === undefined) rawIns.useBrandIdentity = editingStyle.useBrandIdentity;
        if (rawIns.colorGuidelines === undefined && editingStyle.colorGuidelines) rawIns.colorGuidelines = editingStyle.colorGuidelines;
        if (rawIns.aspectRatio === undefined) {
            rawIns.aspectRatio =
                effectiveInputMode === 'video' && editingStyle.isOfficial
                    ? 'original'
                    : (editingStyle.preferredAspectRatio || (effectiveInputMode === 'video' ? 'original' : '9:16'));
        }
        if (rawIns.durationSec === undefined && editingStyle.preferredDurationSec != null && effectiveInputMode === 'script') {
            rawIns.durationSec = editingStyle.preferredDurationSec;
        }
        if (rawIns.upscaleQuality === undefined) rawIns.upscaleQuality = editingStyle.upscaleQuality;
        if (rawIns.enhanceMedia === undefined) rawIns.enhanceMedia = editingStyle.enhanceMedia;
        if (rawIns.denoiseVoice === undefined) rawIns.denoiseVoice = editingStyle.denoiseVoice;
        if (rawIns.enhanceBeauty === undefined) rawIns.enhanceBeauty = editingStyle.enhanceBeauty;
        if (rawIns.stabilizeVolume === undefined) rawIns.stabilizeVolume = editingStyle.stabilizeVolume;
        if (rawIns.stabilizeVideo === undefined) rawIns.stabilizeVideo = editingStyle.stabilizeVideo;
        if (rawIns.useStockImages === undefined) rawIns.useStockImages = editingStyle.useStockImages;
        if (rawIns.useBackgroundMusic === undefined) rawIns.useBackgroundMusic = editingStyle.useBackgroundMusic;
        if (rawIns.useSoundEffects === undefined) rawIns.useSoundEffects = editingStyle.useSoundEffects;
        if (rawIns.useVideoEffects === undefined) rawIns.useVideoEffects = editingStyle.useVideoEffects;
        if (effectiveInputMode === 'script') {
            if (rawIns.voiceMode === undefined && editingStyle.preferredVoiceMode) rawIns.voiceMode = editingStyle.preferredVoiceMode;
            if (rawIns.voiceId === undefined && editingStyle.preferredVoiceId) rawIns.voiceId = editingStyle.preferredVoiceId;
            if (rawIns.voiceStyle === undefined && editingStyle.preferredVoiceStyle) rawIns.voiceStyle = editingStyle.preferredVoiceStyle;
        }
    }

    // Smart Creation Mode Overrides (Voice, Aspect & Character safety)
    if (effectiveInputMode === 'video') {
        rawIns.voiceMode = 'original_audio';
    } else if (effectiveInputMode === 'voice') {
        rawIns.voiceMode = 'custom_audio';
        rawIns.stabilizeVideo = false;
    } else {
        rawIns.stabilizeVideo = false;
        if (rawIns.voiceMode === 'original_audio' || rawIns.voiceMode === 'custom_audio') {
            rawIns.voiceMode = editingStyle?.preferredVoiceMode === 'silent' ? 'silent' : 'ai_voice';
        }
        if (rawIns.aspectRatio === 'original') {
            rawIns.aspectRatio = '9:16';
        }
    }

    const requestedCharacterId =
        effectiveInputMode !== 'video'
            ? String(
                  params.speakingCharacterId !== undefined
                      ? params.speakingCharacterId || ''
                      : rawIns.speakingCharacterId || editingStyle?.linkedCharacterId || ''
              ).trim()
            : '';

    const speakingCharacter = requestedCharacterId
        ? await resolveCharacterForJob({
              userId: params.userId,
              projectId: params.projectId,
              characterId: requestedCharacterId,
          })
        : null;

    const useStockImages = rawIns.useStockImages === true;
    const useBackgroundMusic = rawIns.useBackgroundMusic === true;
    const useSoundEffects = rawIns.useSoundEffects === true;
    const useVideoEffects = rawIns.useVideoEffects === true;

    const clipCount = Array.isArray(effectiveAssets)
        ? effectiveAssets.length
        : Array.isArray(params.sourceAssetUrls)
          ? params.sourceAssetUrls.length
          : 0;
    const stylePreset = editingStyle ? editingStyle.name : (typeof rawIns.style === 'string' ? String(rawIns.style) : undefined);
    const aspectRatio = typeof rawIns.aspectRatio === 'string' ? rawIns.aspectRatio : (effectiveInputMode === 'video' ? 'original' : '9:16');
    const durationSec = Number(rawIns.durationSec || 60);

    // Lookup private (userId, projectId, templateId) persistent capsule
    let capsuleMeta: {
        templateId: string;
        hasCapsule: boolean;
        capsuleR2Key?: string;
        capsuleSha256?: string;
        renderCount: number;
        learnedSummaryMd?: string;
    } | null = null;
    if (editingStyle) {
        const scopedPid = params.projectId || '';
        const capRow = await (prisma as any)?.videoAgentTemplateCapsule
            ?.findUnique?.({
                where: {
                    userId_projectId_templateId: {
                        userId: params.userId,
                        projectId: scopedPid,
                        templateId: editingStyle.id,
                    },
                },
            })
            .catch(() => null);
        capsuleMeta = capRow
            ? {
                  templateId: editingStyle.id,
                  hasCapsule: Number(capRow.renderCount || 0) > 0,
                  capsuleR2Key: String(capRow.capsuleR2Key || ''),
                  capsuleSha256: String(capRow.capsuleSha256 || ''),
                  renderCount: Number(capRow.renderCount || 0),
                  learnedSummaryMd: capRow.learnedSummaryMd ? String(capRow.learnedSummaryMd) : '',
              }
            : {
                  templateId: editingStyle.id,
                  hasCapsule: false,
                  renderCount: 0,
              };
    }

    const styleOverrides =
        editingStyle?.toolOverridesJson &&
        typeof editingStyle.toolOverridesJson === 'object' &&
        Object.keys(editingStyle.toolOverridesJson).length > 0
            ? editingStyle.toolOverridesJson
            : null;
    const reqOverrides =
        rawIns.toolOverrides &&
        typeof rawIns.toolOverrides === 'object' &&
        Object.keys(rawIns.toolOverrides as Record<string, unknown>).length > 0
            ? (rawIns.toolOverrides as Record<string, unknown>)
            : null;
    const mergedOverrides = styleOverrides || reqOverrides ? { ...(styleOverrides || {}), ...(reqOverrides || {}) } : null;

    const toolInput = {
        prompt: params.prompt,
        inputMode: effectiveInputMode,
        renderMode,
        stylePreset,
        clipCount,
        useStockImages,
        useBackgroundMusic,
        useSoundEffects,
        useVideoEffects,
        enhanceMedia: rawIns.enhanceMedia !== false,
        voiceMode: typeof rawIns.voiceMode === 'string' ? String(rawIns.voiceMode) : undefined,
        hasSpeakingCharacter: Boolean(speakingCharacter),
        allow3D: params.allow3D !== false && renderMode === '3d',
        hasCapsule: Boolean(capsuleMeta?.hasCapsule),
        toolOverrides: mergedOverrides,
    };

    const toolHash = crypto
        .createHash('sha1')
        .update(`${params.prompt.slice(0, 400)}|${effectiveInputMode}|${renderMode}|${stylePreset || ''}|${clipCount}|${useStockImages}|${useBackgroundMusic}|${useSoundEffects}|${useVideoEffects}|${Boolean(speakingCharacter)}|${toolInput.allow3D}|${toolInput.hasCapsule}|${JSON.stringify(toolInput.toolOverrides || {})}`)
        .digest('hex');

    const toolCacheKey = `va:toolplan:v2:${toolHash}`;
    const toolPlan = await getOrSetCacheJson(
        toolCacheKey,
        600,
        () => Promise.resolve(buildDeterministicToolPlan(toolInput)),
        { l1CapSec: 30 },
    );

    const shouldFetchOpenverse =
        useStockImages ||
        (rawIns.useStockImages !== false && toolPlan.selectedTools.includes('openverse'));

    const effectiveSkillIds =
        Array.isArray(params.skillIds)
            ? params.skillIds.map(String)
            : Array.isArray(rawIns.skillIds)
              ? rawIns.skillIds.map(String)
              : (editingStyle?.defaultSkillIds || []);

    const stockHash = crypto
        .createHash('sha1')
        .update(`${params.prompt.slice(0, 300)}|${aspectRatio}|${durationSec}|${shouldFetchOpenverse}|${useBackgroundMusic}|${useSoundEffects}|${useVideoEffects}`)
        .digest('hex');

    const [curatedStockAssets, resolvedSkills] = await Promise.all([
        shouldFetchOpenverse || useBackgroundMusic || useSoundEffects || useVideoEffects
            ? getOrSetCacheJson(
                  `va:stockplan:v1:${stockHash}`,
                  600,
                  () =>
                      Promise.race([
                          curateMediaForRenderJob({
                              prompt: params.prompt,
                              aspectRatio,
                              durationSec,
                              useStockImages: shouldFetchOpenverse,
                              useBackgroundMusic,
                              useSoundEffects,
                              useVideoEffects,
                          }),
                          new Promise<null>((r) => setTimeout(() => r(null), 2500)),
                      ]).catch(() => null),
                  { l1CapSec: 30 },
              )
            : Promise.resolve(null),
        resolveSkillsForJob({
            userId: params.userId,
            projectId: params.projectId,
            skillIds: effectiveSkillIds,
            prompt: params.prompt,
            stylePreset,
            renderMode,
            enhanceMedia: rawIns.enhanceMedia !== false,
            useStockImages: shouldFetchOpenverse,
            useSoundEffects,
            useVideoEffects,
            hasSpeakingCharacter: Boolean(speakingCharacter),
            inputMode: effectiveInputMode,
            extraSkillSlugs: toolPlan.skillSlugs,
            omitBuiltInBody: true,
        }),
    ]);

    const mergedInstructions: Record<string, any> = {
        ...rawIns,
        inputMode: effectiveInputMode,
        renderMode,
        skillIds: effectiveSkillIds,
        useStockImages: shouldFetchOpenverse,
        useBackgroundMusic,
        useSoundEffects,
        useVideoEffects,
        toolPlan,
        selectedSkills: resolvedSkills,
        ...(capsuleMeta ? { capsuleMeta } : {}),
        ...(Array.isArray(effectiveAssets) ? { sourceAssets: effectiveAssets } : {}),
    };

    if (speakingCharacter) {
        mergedInstructions.speakingCharacterId = speakingCharacter.id;
        mergedInstructions.speakingCharacter = speakingCharacter;
    } else {
        delete mergedInstructions.speakingCharacterId;
        delete mergedInstructions.speakingCharacter;
    }

    if (curatedStockAssets) {
        mergedInstructions.curatedStockAssets = curatedStockAssets;
    } else {
        delete mergedInstructions.curatedStockAssets;
    }

    if (editingStyle) {
        mergedInstructions.editingStyle = editingStyle;
        mergedInstructions.style = editingStyle.name;
    } else if (params.styleId === null || params.styleId === '') {
        delete mergedInstructions.editingStyle;
    }

    return {
        styleId: editingStyle ? editingStyle.id : (params.styleId === '' ? null : params.styleId ?? null),
        instructions: mergedInstructions,
    };
}

// ─── Render Jobs (Strictly scoped to req.user.id) ─────────────────────────────

router.post('/jobs', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        // Per-user submit rate guard (20/min) across cluster via Redis
        const adapter = getSharedCacheAdapter();
        if (adapter) {
            const cnt = await adapter.incrEx(`va:submit_rl:v1:${userId}`, 60).catch(() => 1);
            if (cnt > Math.max(10, Number(process.env.RENDER_SUBMIT_LIMIT_PER_MIN || 25))) {
                res.setHeader('Retry-After', '60');
                return res.status(429).json({
                    success: false,
                    code: 'RATE_LIMITED',
                    error: 'Too many render submissions in a short burst. Please wait a few seconds.',
                });
            }
        }
        const { provider, prompt, instructions, sourceAssetUrls, sourceAssets, calendarPieceId, skillIds, styleId, templateId, speakingCharacterId } = req.body || {};
        const projectId = (await resolveHttpProjectScope(req, userId, { fromBody: true, requiredIfUserHasProjects: true })) ?? undefined;
        const ent = await getRequestEntitlements(req);
        const allow3D = ent ? hasPlanFeature(ent.planId, 'video_3d') : true;

        const rawInsCheck = (instructions && typeof instructions === 'object' ? instructions : {}) as Record<string, any>;
        const studioType = String(rawInsCheck.studioType || '').toLowerCase().trim();
        if (studioType === 'shorts_caption') {
            const rawAssetsList = Array.isArray(sourceAssets) ? sourceAssets : (Array.isArray(rawInsCheck.sourceAssets) ? rawInsCheck.sourceAssets : []);
            const hasVideoClip =
                rawAssetsList.some((a: any) => String(a?.category || '').toLowerCase() === 'video' || String(a?.mimeType || '').toLowerCase().startsWith('video/')) ||
                (Array.isArray(sourceAssetUrls) && sourceAssetUrls.some((u: any) => /\.(mp4|mov|webm|m4v)(\?|$)/i.test(String(u))));
            if (!hasVideoClip) {
                throw new VideoAgentError(400, 'VIDEO_CLIP_REQUIRED_FOR_SHORTS_CAPTIONS', 'Shorts Caption Editing accepts uploaded video clips only.');
            }
        }

        const resolvedTemplateId = templateId ? String(templateId) : (styleId ? String(styleId) : null);
        const enriched = await enrichRenderInstructions({
            userId,
            projectId,
            prompt: String(prompt || ''),
            rawInstructions: instructions,
            sourceAssets,
            sourceAssetUrls,
            styleId: resolvedTemplateId,
            skillIds,
            speakingCharacterId: speakingCharacterId ? String(speakingCharacterId) : undefined,
            allow3D,
        });

        const insObj = (enriched.instructions || {}) as Record<string, any>;
        const requestedDurationSec = insObj.durationSec != null ? Number(insObj.durationSec) : null;
        let assetDurationSec = extractMaxAssetDurationSec(insObj);
        const assetKeys = Array.isArray(insObj.sourceAssets)
            ? insObj.sourceAssets.map((a: any) => String(a?.key || '')).filter(Boolean)
            : [];
        if (assetKeys.length > 0 && (prisma as any)?.studioMediaAsset?.findMany) {
            const dbAssets: Array<{ durationMs?: number | null }> = await (prisma as any).studioMediaAsset
                .findMany({
                    where: { userId, r2Key: { in: assetKeys }, deletedAt: null },
                    select: { durationMs: true },
                })
                .catch(() => []);
            const maxDbSec = dbAssets.reduce(
                (mx, row) => Math.max(mx, Math.round(Number(row?.durationMs || 0) / 1000)),
                0,
            );
            if (maxDbSec > 0) {
                assetDurationSec = assetDurationSec != null ? Math.max(assetDurationSec, maxDbSec) : maxDbSec;
            }
        }
        if (studioType !== 'shorts_caption' && assetDurationSec != null && assetDurationSec > 180) {
            throw new VideoAgentError(
                400,
                'MEDIA_TOO_LONG',
                'AI Video Studio supports videos up to 3 minutes (180s). Use Shorts Caption Editor for videos up to 10 minutes.',
            );
        }
        const effectiveDurationSec =
            requestedDurationSec != null && assetDurationSec != null
                ? Math.max(requestedDurationSec, assetDurationSec)
                : (requestedDurationSec ?? assetDurationSec);
        const is3dJob = detectExplicit3dRequest(insObj);

        const reservation = await reserveVideoRenderQuota(req, {
            is3d: is3dJob,
            durationSec: effectiveDurationSec,
        });

        const billingSnapshot = (req as any).__billingStatus;
        if (ent || billingSnapshot) {
            insObj.billingSnapshot = {
                planId: String(ent?.planId || billingSnapshot?.planId || billingSnapshot?.passDetails?.planId || ''),
                planTier: String(billingSnapshot?.planTier || billingSnapshot?.passDetails?.planTier || ''),
            };
        }

        let job: any;
        try {
            job = await createRenderJob({
                userId,
                provider: provider ? normalizeProvider(String(provider)) : undefined,
                prompt: String(prompt || ''),
                instructions: enriched.instructions,
                sourceAssetUrls: Array.isArray(sourceAssetUrls) ? sourceAssetUrls.map(String) : [],
                projectId: projectId ?? null,
                calendarPieceId: calendarPieceId ? String(calendarPieceId) : null,
                styleId: enriched.styleId,
                skipBillingRecheck: Boolean(billingSnapshot),
                activeExtraProjectsCount:
                    typeof billingSnapshot?.activeExtraProjectsCount === 'number'
                        ? Number(billingSnapshot.activeExtraProjectsCount)
                        : undefined,
            });
        } catch (err) {
            if (reservation.reserved) {
                await releaseVideoRenderQuotaOnSetupFailure(userId, reservation.cycleKey);
            }
            throw err;
        }
        return res.status(201).json({ success: true, job });
    } catch (err) {
        return handleError(res, err);
    }
});

router.post('/jobs/:id/revise', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const { prompt, instructions, provider, projectId, styleId, skillIds, speakingCharacterId, sourceAssets } = req.body || {};
        const prev = await getUserRenderJob({
            userId,
            jobId: String(req.params.id),
            projectId: projectId ? String(projectId) : undefined,
        });

        const ent = await getRequestEntitlements(req);
        const allow3D = ent ? hasPlanFeature(ent.planId, 'video_3d') : true;

        const prevIns = prev.instructions && typeof prev.instructions === 'object' ? (prev.instructions as Record<string, any>) : {};
        const reqInsObj = instructions && typeof instructions === 'object' ? (instructions as Record<string, any>) : {};
        const nextRawIns: Record<string, any> = { ...prevIns, ...reqInsObj };

        const explicitStyleKey = styleId !== undefined;
        const effectiveStyleId = explicitStyleKey
            ? (styleId ? String(styleId) : null)
            : (prev.styleId ? String(prev.styleId) : null);
        const templateChangedOrCleared =
            explicitStyleKey && String(effectiveStyleId || '') !== String(prev.styleId || '');

        if (templateChangedOrCleared) {
            if (reqInsObj.renderMode === undefined) delete nextRawIns.renderMode;
            if (reqInsObj.toolOverrides === undefined) delete nextRawIns.toolOverrides;
            if (reqInsObj.colorGuidelines === undefined) delete nextRawIns.colorGuidelines;
            delete nextRawIns.editingStyle;
            delete nextRawIns.capsuleMeta;
            delete nextRawIns.toolPlan;
            if (!effectiveStyleId) {
                delete nextRawIns.templateId;
                delete nextRawIns.styleId;
            }
        }

        const enriched = await enrichRenderInstructions({
            userId,
            projectId: prev.projectId || (projectId ? String(projectId) : undefined),
            prompt: String(prompt || prev.prompt || ''),
            rawInstructions: nextRawIns,
            sourceAssets,
            sourceAssetUrls: Array.isArray(prevIns.sourceAssets) ? prevIns.sourceAssets.map((a: any) => a?.url).filter(Boolean) : undefined,
            styleId: effectiveStyleId,
            skillIds,
            speakingCharacterId:
                speakingCharacterId !== undefined
                    ? (speakingCharacterId ? String(speakingCharacterId) : null)
                    : undefined,
            allow3D,
        });

        const revIns = (enriched.instructions || {}) as Record<string, any>;
        const revStudioType = String(revIns.studioType || '').toLowerCase().trim();
        let revAssetDurationSec = extractMaxAssetDurationSec(revIns);
        const revAssetKeys = Array.isArray(revIns.sourceAssets)
            ? revIns.sourceAssets.map((a: any) => String(a?.key || '')).filter(Boolean)
            : [];
        if (revAssetKeys.length > 0 && (prisma as any)?.studioMediaAsset?.findMany) {
            const dbAssets: Array<{ durationMs?: number | null }> = await (prisma as any).studioMediaAsset
                .findMany({
                    where: { userId, r2Key: { in: revAssetKeys }, deletedAt: null },
                    select: { durationMs: true },
                })
                .catch(() => []);
            const maxDbSec = dbAssets.reduce(
                (mx, row) => Math.max(mx, Math.round(Number(row?.durationMs || 0) / 1000)),
                0,
            );
            if (maxDbSec > 0) {
                revAssetDurationSec = revAssetDurationSec != null ? Math.max(revAssetDurationSec, maxDbSec) : maxDbSec;
            }
        }
        if (revStudioType !== 'shorts_caption' && revAssetDurationSec != null && revAssetDurationSec > 180) {
            throw new VideoAgentError(
                400,
                'MEDIA_TOO_LONG',
                'AI Video Studio supports videos up to 3 minutes (180s). Use Shorts Caption Editor for videos up to 10 minutes.',
            );
        }

        const billingSnapshot = (req as any).__billingStatus;
        if (ent || billingSnapshot) {
            revIns.billingSnapshot = {
                planId: String(ent?.planId || billingSnapshot?.planId || billingSnapshot?.passDetails?.planId || ''),
                planTier: String(billingSnapshot?.planTier || billingSnapshot?.passDetails?.planTier || ''),
            };
        }

        if (ent) {
            if (!allow3D && detectExplicit3dRequest(revIns)) {
                throw new PlanFeatureLockedError({
                    code: 'PLAN_FEATURE_LOCKED',
                    feature: 'video_3d',
                    currentPlanId: ent.planId,
                    requiredPlanId: 'creator_1000',
                    message: '3D AI videos (Three.js, Blender & PBR scenes) unlock on Creator (₹999/mo) and Pro (₹1,499/mo).',
                });
            }
            const durSec = revIns.durationSec != null ? Number(revIns.durationSec) : null;
            const effectiveRevDur =
                durSec != null && revAssetDurationSec != null
                    ? Math.max(durSec, revAssetDurationSec)
                    : (durSec ?? revAssetDurationSec);
            if (effectiveRevDur != null && Number.isFinite(effectiveRevDur) && effectiveRevDur > ent.maxVideoDurationSec) {
                const maxLabel = ent.maxVideoDurationSec === 90 ? '1 min 30 sec' : `${Math.round(ent.maxVideoDurationSec / 60)} min`;
                throw new PlanFeatureLockedError({
                    code: 'PLAN_DURATION_EXCEEDED',
                    feature: 'video_duration',
                    currentPlanId: ent.planId,
                    requiredPlanId: ent.planId === 'starter_500' || ent.planId === 'trial' ? 'creator_1000' : 'pro_1500',
                    message: `Max video duration on ${ent.planName} is ${maxLabel} (${ent.maxVideoDurationSec}s). Upgrade to Creator (₹999/mo) for up to 3 minutes.`,
                });
            }
            const family = await countRenderFamilyRevisions(userId, String(prev.id));
            const usedRevisions = Math.max(Number(prev.revisionCount || 0), family.revisionCount);
            if (usedRevisions >= ent.maxRevisionsPerVideo) {
                throw new PlanFeatureLockedError({
                    code: 'PLAN_REVISION_LIMIT_REACHED',
                    feature: 'video_revision',
                    currentPlanId: ent.planId,
                    requiredPlanId: ent.planId === 'starter_500' || ent.planId === 'trial' ? 'creator_1000' : 'pro_1500',
                    message: `Your ${ent.planName} plan allows ${ent.maxRevisionsPerVideo} revision${ent.maxRevisionsPerVideo === 1 ? '' : 's'} per video. Upgrade to Creator (₹999/mo) for 3 revisions.`,
                });
            }
        }

        const job = await reviseRenderJob({
            userId,
            jobId: String(req.params.id),
            projectId: projectId ? String(projectId) : undefined,
            provider: provider ? normalizeProvider(String(provider)) : undefined,
            prompt: String(prompt || ''),
            styleId: enriched.styleId,
            instructions: enriched.instructions,
        });
        return res.status(201).json({ success: true, job });
    } catch (err) {
        return handleError(res, err);
    }
});

router.post('/jobs/:id/resume', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const { provider, prompt, projectId } = req.body || {};
        const job = await resumeRenderJob({
            userId,
            jobId: String(req.params.id),
            projectId: projectId ? String(projectId) : undefined,
            provider: provider ? normalizeProvider(String(provider)) : undefined,
            prompt: prompt ? String(prompt) : undefined,
        });
        return res.status(201).json({ success: true, job });
    } catch (err) {
        return handleError(res, err);
    }
});

router.get('/jobs', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const projectId = (await resolveHttpProjectScope(req, userId, { requiredIfUserHasProjects: true })) ?? undefined;
        const jobs = await listUserRenderJobs({
            userId,
            projectId,
            limit: req.query.limit ? Number(req.query.limit) : 25,
            grouped: req.query.grouped === 'true' || req.query.grouped === '1',
        });
        return res.json({ success: true, jobs });
    } catch (err) {
        return handleError(res, err);
    }
});

router.get('/jobs/:id/versions', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const projectId = req.query.projectId ? String(req.query.projectId) : undefined;
        const out = await getJobVersionHistory({ userId, jobId: String(req.params.id), projectId });
        return res.json({ success: true, ...out });
    } catch (err) {
        return handleError(res, err);
    }
});

router.get('/jobs/:id', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const projectId = req.query.projectId ? String(req.query.projectId) : undefined;
        const job = await getUserRenderJob({ userId, jobId: String(req.params.id), projectId });
        return res.json({ success: true, job });
    } catch (err) {
        return handleError(res, err);
    }
});

router.post('/jobs/:id/social-copy', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const projectId = (req.body?.projectId ?? req.query.projectId)
            ? String(req.body?.projectId ?? req.query.projectId)
            : undefined;
        const copy = await generateSocialCopyForJob({
            userId,
            jobId: String(req.params.id),
            projectId,
            force: req.body?.force === true,
        });
        return res.json({ success: true, ...copy });
    } catch (err) {
        return handleError(res, err);
    }
});

router.get('/jobs/:id/media', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const job = await getUserRenderJob({ userId, jobId: String(req.params.id) });
        const db = prisma as any;
        const row = await db.videoRenderJob.findFirst({
            where: { id: job.id, userId },
            select: { outputVideoKey: true },
        });
        if (!row?.outputVideoKey || !isR2Configured()) {
            throw new VideoAgentError(404, 'VIDEO_NOT_READY', 'Rendered video file is not available yet.');
        }

        // Support zero-proxy signed R2 redirect (`?redirect=1`) so Node doesn't hold sockets streaming large MP4s
        if (req.query.redirect === '1' || req.query.redirect === 'true') {
            const signedUrl = createR2PresignedGetUrl(String(row.outputVideoKey), 3600);
            res.setHeader('Cache-Control', 'private, max-age=300');
            return res.redirect(302, signedUrl);
        }

        const rangeHeader = typeof req.headers.range === 'string' ? req.headers.range : undefined;
        const obj = await getR2ObjectStream(String(row.outputVideoKey), rangeHeader);
        if (!obj?.Body) {
            throw new VideoAgentError(404, 'VIDEO_NOT_FOUND', 'Rendered video object was not found in storage.');
        }

        res.setHeader('Content-Type', obj.ContentType || 'video/mp4');
        res.setHeader('Accept-Ranges', 'bytes');
        res.setHeader('Cache-Control', 'private, max-age=3600');
        res.setHeader('Content-Disposition', `inline; filename="trimqa_2d_${job.id.slice(0, 8)}.mp4"`);
        if (obj.ContentLength !== undefined) {
            res.setHeader('Content-Length', String(obj.ContentLength));
        }
        if (obj.ContentRange) {
            res.setHeader('Content-Range', obj.ContentRange);
            res.status(206);
        } else {
            res.status(200);
        }

        const bodyStream = obj.Body as NodeJS.ReadableStream;
        bodyStream.on('error', () => {
            if (!res.headersSent) res.status(502).end();
            else res.destroy();
        });
        bodyStream.pipe(res);
    } catch (err) {
        return handleError(res, err);
    }
});

router.post('/jobs/:id/cancel', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const projectId = (req.body?.projectId ?? req.query.projectId)
            ? String(req.body?.projectId ?? req.query.projectId)
            : undefined;
        const job = await cancelUserRenderJob({ userId, jobId: String(req.params.id), projectId });
        return res.json({ success: true, job });
    } catch (err) {
        return handleError(res, err);
    }
});

router.delete('/jobs/:id', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const projectId = (req.query.projectId ?? req.body?.projectId)
            ? String(req.query.projectId ?? req.body?.projectId)
            : undefined;
        const deleteFamily =
            req.query.family === 'true' ||
            req.query.family === '1' ||
            req.body?.family === true;
        const ent = await getRequestEntitlements(req);
        if (ent && !ent.allowDeleteCreatedVideos) {
            const target = await getUserRenderJob({ userId, jobId: String(req.params.id), projectId }).catch(() => null);
            const targetNonFailed = Boolean(target && String(target.status || '').toUpperCase() !== 'FAILED');
            const familyNonFailed = deleteFamily
                ? (await countRenderFamilyRevisions(userId, String(req.params.id))).familyHasNonFailed
                : false;
            if (targetNonFailed || familyNonFailed) {
                throw new PlanFeatureLockedError({
                    code: 'PLAN_FEATURE_LOCKED',
                    feature: 'delete_created_video',
                    currentPlanId: ent.planId,
                    message: 'Created Studio videos cannot be deleted from your account.',
                });
            }
        }
        const out = await deleteUserRenderJob({ userId, jobId: String(req.params.id), projectId, deleteFamily });
        return res.json({ success: true, ...out });
    } catch (err) {
        return handleError(res, err);
    }
});

router.delete('/jobs/:id/checkpoint', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const projectId = (req.query.projectId ?? req.body?.projectId)
            ? String(req.query.projectId ?? req.body?.projectId)
            : undefined;
        const out = await deleteUserJobCheckpoint({ userId, jobId: String(req.params.id), projectId });
        return res.json({ success: true, ...out });
    } catch (err) {
        return handleError(res, err);
    }
});

router.post('/jobs/batch-delete', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const jobIds = Array.isArray(req.body?.jobIds) ? req.body.jobIds.map(String) : [];
        const target = req.body?.target === 'checkpoints' ? 'checkpoints' : 'history';
        const projectId = req.body?.projectId ? String(req.body.projectId) : undefined;
        if (target === 'history' && jobIds.length > 0) {
            const ent = await getRequestEntitlements(req);
            if (ent && !ent.allowDeleteCreatedVideos && typeof (prisma as any).videoRenderJob?.count === 'function') {
                const nonFailed = await (prisma as any).videoRenderJob
                    .count({
                        where: { id: { in: jobIds }, userId, status: { not: 'FAILED' } },
                    })
                    .catch(() => 0);
                if (nonFailed > 0) {
                    throw new PlanFeatureLockedError({
                        code: 'PLAN_FEATURE_LOCKED',
                        feature: 'delete_created_video',
                        currentPlanId: ent.planId,
                        message: 'Created Studio videos cannot be deleted from your account.',
                    });
                }
            }
        }
        const out = await batchDeleteUserRenderItems({ userId, jobIds, target, projectId });
        return res.json({ success: true, ...out });
    } catch (err) {
        return handleError(res, err);
    }
});

// ─── Speaking Character Builder & Manager (project-isolated) ────────────────

router.get('/characters', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const projectId = req.query.projectId ? String(req.query.projectId) : undefined;
        const search = req.query.search ? String(req.query.search) : undefined;
        const characters = await listUserCharacters({ userId, projectId, search });
        return res.json({ success: true, characters });
    } catch (err) {
        return handleError(res, err);
    }
});

router.post('/characters/preview', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const { projectId, descriptionPrompt, existingCharacterId, preferredProvider } = req.body || {};
        const session = await startCharacterPreviewSession({
            userId,
            projectId: projectId ? String(projectId) : undefined,
            descriptionPrompt: String(descriptionPrompt || ''),
            existingCharacterId: existingCharacterId ? String(existingCharacterId) : undefined,
            preferredProvider: preferredProvider ? normalizeProvider(String(preferredProvider)) : undefined,
        });
        return res.status(202).json({ success: true, session });
    } catch (err) {
        return handleError(res, err);
    }
});

router.get('/characters/preview/:sessionId', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const projectId = req.query.projectId ? String(req.query.projectId) : undefined;
        const session = await getCharacterPreviewSession({
            userId,
            projectId,
            sessionId: String(req.params.sessionId),
        });
        return res.json({ success: true, session });
    } catch (err) {
        return handleError(res, err);
    }
});

router.post('/characters', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const {
            projectId,
            name,
            descriptionPrompt,
            visualSpecJson,
            characterCode,
            generatedByProvider,
            previewImageKey,
            previewImageUrl,
        } = req.body || {};
        const character = await createUserCharacter({
            userId,
            projectId: projectId ? String(projectId) : undefined,
            name: String(name || ''),
            descriptionPrompt: String(descriptionPrompt || ''),
            visualSpecJson,
            characterCode: characterCode !== undefined ? (characterCode ? String(characterCode) : null) : undefined,
            generatedByProvider: generatedByProvider !== undefined ? (generatedByProvider ? String(generatedByProvider) : null) : undefined,
            previewImageKey: previewImageKey ? String(previewImageKey) : null,
            previewImageUrl: previewImageUrl ? String(previewImageUrl) : null,
        });
        return res.status(201).json({ success: true, character });
    } catch (err) {
        return handleError(res, err);
    }
});

router.patch('/characters/:id', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const {
            projectId,
            name,
            descriptionPrompt,
            visualSpecJson,
            characterCode,
            generatedByProvider,
            previewImageKey,
            previewImageUrl,
        } = req.body || {};
        const character = await updateUserCharacter({
            userId,
            projectId: projectId ? String(projectId) : undefined,
            characterId: String(req.params.id),
            name: name !== undefined ? String(name) : undefined,
            descriptionPrompt: descriptionPrompt !== undefined ? String(descriptionPrompt) : undefined,
            visualSpecJson,
            characterCode: characterCode !== undefined ? (characterCode ? String(characterCode) : null) : undefined,
            generatedByProvider: generatedByProvider !== undefined ? (generatedByProvider ? String(generatedByProvider) : null) : undefined,
            previewImageKey: previewImageKey !== undefined ? (previewImageKey ? String(previewImageKey) : null) : undefined,
            previewImageUrl: previewImageUrl !== undefined ? (previewImageUrl ? String(previewImageUrl) : null) : undefined,
        });
        return res.json({ success: true, character });
    } catch (err) {
        return handleError(res, err);
    }
});

router.delete('/characters/:id', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = requireUser(req);
        const projectId = (req.query.projectId ?? req.body?.projectId)
            ? String(req.query.projectId ?? req.body?.projectId)
            : undefined;
        const out = await deleteUserCharacter({
            userId,
            projectId,
            characterId: String(req.params.id),
        });
        return res.json({ success: true, ...out });
    } catch (err) {
        return handleError(res, err);
    }
});

// ─── Internal Worker Callback Router (secured by RENDER_WORKER_SECRET) ────────

export const videoAgentInternalRouter = Router();

function verifyWorkerSecret(provided: string | undefined): boolean {
    const expected = (process.env.RENDER_WORKER_SECRET || '').trim();
    if (!expected || !provided) return false;
    const a = Buffer.from(provided, 'utf8');
    const b = Buffer.from(expected, 'utf8');
    if (a.length !== b.length) return false;
    return crypto.timingSafeEqual(a, b);
}

videoAgentInternalRouter.post('/worker-heartbeat', async (req, res) => {
    try {
        const secret = String(req.headers['x-render-worker-secret'] || '');
        if (!verifyWorkerSecret(secret)) {
            return res.status(401).json({ success: false, error: 'Unauthorized worker heartbeat.' });
        }
        const payload = req.body && typeof req.body === 'object' ? req.body : {};
        memoryWorkerHealth = payload;
        try {
            if (redis && redis.status === 'ready') {
                await redis.set(WORKER_HEALTH_KEY, JSON.stringify(payload), 'EX', 180);
            }
        } catch {
            // Non-fatal
        }
        return res.json({ success: true });
    } catch (err) {
        return handleError(res, err);
    }
});

videoAgentInternalRouter.post('/jobs/:id/notify', async (req, res) => {
    try {
        const secret = String(req.headers['x-render-worker-secret'] || '');
        if (!verifyWorkerSecret(secret)) {
            return res.status(401).json({ success: false, error: 'Unauthorized worker callback.' });
        }
        const db = prisma as any;
        const job = await db.videoRenderJob.findUnique({ where: { id: String(req.params.id) } });
        if (!job) {
            return res.status(404).json({ success: false, error: 'Job not found.' });
        }
        await notifyJobOutcome(job);
        return res.json({ success: true });
    } catch (err) {
        return handleError(res, err);
    }
});

videoAgentInternalRouter.get('/autoscaler/status', async (req, res) => {
    try {
        const secret = String(req.headers['x-render-worker-secret'] || '');
        if (!verifyWorkerSecret(secret)) {
            return res.status(401).json({ success: false, error: 'Unauthorized autoscaler inspection.' });
        }
        const { WorkerAutoscalerService, loadAutoscalerConfig } = await import(
            '../../../services/infra/worker-autoscaler.service'
        );
        return res.json({
            success: true,
            config: loadAutoscalerConfig(),
            state: await WorkerAutoscalerService.getStateSnapshotAsync(),
        });
    } catch (err) {
        return handleError(res, err);
    }
});

export default router;
