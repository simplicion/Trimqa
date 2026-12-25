import { Router, Response } from 'express';
import crypto from 'crypto';
import fs from 'fs';
import os from 'os';
import path from 'path';
import multer from 'multer';
import { prisma } from '@workspace/db';
import { AuthenticatedRequest } from '../../../middleware/auth';
import { redis } from '../../../config/redis';
import { getR2PublicUrl, isR2Configured, streamFileToR2 } from '../../../services/storage/r2-storage';
import { isVaultConfigured } from './video-agent-vault';
import {
    ATTACHMENT_LIMITS,
    ALLOWED_VOICE_IDS,
    VOICE_CATALOG,
    classifyAndValidateUpload,
} from './video-agent-guard';
import {
    VideoAgentError,
    cancelUserRenderJob,
    completeAgentAuthSession,
    connectAgentApiKey,
    createRenderJob,
    deleteUserRenderJob,
    disconnectAgentProvider,
    getUserRenderJob,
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
    createUserEditingStyle,
    deleteUserEditingStyle,
    listUserEditingStyles,
    resolveEditingStyleForJob,
    updateUserEditingStyle,
} from './video-agent-styles.service';
import {
    disableCalendarAi2dBatch,
    listCalendarAi2dAutomations,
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

function requireIdentity(req: AuthenticatedRequest) {
    const userId = req.user?.id;
    const companyId = req.user?.companyId || req.companyId;
    if (!userId || !companyId) {
        throw new VideoAgentError(401, 'AUTH_REQUIRED', 'Authentication required.');
    }
    return { userId: String(userId), companyId: String(companyId) };
}

function handleError(res: Response, err: any) {
    const status = Number(err?.statusCode || err?.status || 500);
    const code = err?.code || 'INTERNAL_ERROR';
    const message = status >= 500 ? (err?.message || 'Unexpected video agent error.') : err?.message;
    if (status >= 500) {
        console.error('[video-agent]', err);
    }
    return res.status(status).json({ success: false, code, error: message });
}

// ─── Agent Accounts (Strictly scoped to req.user.id) ──────────────────────────

router.get('/accounts', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const { userId, companyId } = requireIdentity(req);
        const data = await listUserAgentAccounts(userId, companyId);
        return res.json({ success: true, ...data });
    } catch (err) {
        return handleError(res, err);
    }
});

router.post('/accounts/:provider/auth/start', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const { userId, companyId } = requireIdentity(req);
        const provider = normalizeProvider(req.params.provider);
        const session = await startAgentAuthSession({ userId, companyId, provider });
        return res.status(201).json({ success: true, ...session });
    } catch (err) {
        return handleError(res, err);
    }
});

router.post('/accounts/:provider/auth/complete', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const { userId, companyId } = requireIdentity(req);
        const provider = normalizeProvider(req.params.provider);
        const { sessionId, authCode, sessionBundle, accountLabel, tokenExpiresAt } = req.body || {};
        if (!sessionId) {
            throw new VideoAgentError(400, 'SESSION_ID_REQUIRED', 'sessionId is required.');
        }
        const account = await completeAgentAuthSession({
            userId,
            companyId,
            provider,
            sessionId: String(sessionId),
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

router.post('/accounts/:provider/api-key', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const { userId, companyId } = requireIdentity(req);
        const provider = normalizeProvider(req.params.provider);
        const { apiKey, accountLabel } = req.body || {};
        const account = await connectAgentApiKey({
            userId,
            companyId,
            provider,
            apiKey: String(apiKey || ''),
            accountLabel: accountLabel ? String(accountLabel) : undefined,
        });
        return res.json({ success: true, account });
    } catch (err) {
        return handleError(res, err);
    }
});

router.patch('/accounts/:provider/default', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const { userId, companyId } = requireIdentity(req);
        const provider = normalizeProvider(req.params.provider);
        const account = await setDefaultAgentProvider({ userId, companyId, provider });
        return res.json({ success: true, account });
    } catch (err) {
        return handleError(res, err);
    }
});

router.delete('/accounts/:provider', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const { userId, companyId } = requireIdentity(req);
        const provider = normalizeProvider(req.params.provider);
        const account = await disconnectAgentProvider({ userId, companyId, provider });
        return res.json({ success: true, account });
    } catch (err) {
        return handleError(res, err);
    }
});

// ─── Skills Library (Built-in Base + Extracted + Private User Custom Skills) ──

router.get('/skills', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const { userId, companyId } = requireIdentity(req);
        const data = await listUserVideoSkills({
            userId,
            companyId,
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
        const { userId, companyId } = requireIdentity(req);
        const { name, description, instructionsMd, category, tags } = req.body || {};
        const skill = await createCustomVideoSkill({
            userId,
            companyId,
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
        const { userId, companyId } = requireIdentity(req);
        const { name, description, instructionsMd, tags } = req.body || {};
        const skill = await updateCustomVideoSkill({
            userId,
            companyId,
            skillId: String(req.params.id),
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
        const { userId, companyId } = requireIdentity(req);
        const out = await deleteCustomVideoSkill({ userId, companyId, skillId: String(req.params.id) });
        return res.json({ success: true, ...out });
    } catch (err) {
        return handleError(res, err);
    }
});

// ─── Unlimited Personal Editing Styles + Reference MP4 Videos ────────────────

router.get('/styles', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const { userId, companyId } = requireIdentity(req);
        const styles = await listUserEditingStyles({
            userId,
            companyId,
            search: req.query.search ? String(req.query.search) : undefined,
        });
        return res.json({ success: true, styles });
    } catch (err) {
        return handleError(res, err);
    }
});

router.post('/styles', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const { userId, companyId } = requireIdentity(req);
        const {
            name,
            description,
            guidelinesPrompt,
            referenceAssets,
            defaultSkillIds,
            preferredAspectRatio,
            preferredVoiceMode,
            preferredVoiceId,
            isDefault,
        } = req.body || {};
        const style = await createUserEditingStyle({
            userId,
            companyId,
            name: String(name || ''),
            description: description ? String(description) : undefined,
            guidelinesPrompt: String(guidelinesPrompt || ''),
            referenceAssets: Array.isArray(referenceAssets) ? referenceAssets : [],
            defaultSkillIds: Array.isArray(defaultSkillIds) ? defaultSkillIds.map(String) : [],
            preferredAspectRatio: preferredAspectRatio ? String(preferredAspectRatio) : undefined,
            preferredVoiceMode: preferredVoiceMode ? String(preferredVoiceMode) : undefined,
            preferredVoiceId: preferredVoiceId ? String(preferredVoiceId) : undefined,
            isDefault: Boolean(isDefault),
        });
        return res.status(201).json({ success: true, style });
    } catch (err) {
        return handleError(res, err);
    }
});

router.patch('/styles/:id', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const { userId, companyId } = requireIdentity(req);
        const body = req.body || {};
        const style = await updateUserEditingStyle({
            userId,
            companyId,
            styleId: String(req.params.id),
            ...(body.name !== undefined ? { name: String(body.name) } : {}),
            ...(body.description !== undefined ? { description: body.description ? String(body.description) : null } : {}),
            ...(body.guidelinesPrompt !== undefined ? { guidelinesPrompt: String(body.guidelinesPrompt) } : {}),
            ...(body.referenceAssets !== undefined ? { referenceAssets: Array.isArray(body.referenceAssets) ? body.referenceAssets : [] } : {}),
            ...(body.defaultSkillIds !== undefined ? { defaultSkillIds: Array.isArray(body.defaultSkillIds) ? body.defaultSkillIds.map(String) : [] } : {}),
            ...(body.preferredAspectRatio !== undefined ? { preferredAspectRatio: body.preferredAspectRatio ? String(body.preferredAspectRatio) : null } : {}),
            ...(body.preferredVoiceMode !== undefined ? { preferredVoiceMode: body.preferredVoiceMode ? String(body.preferredVoiceMode) : null } : {}),
            ...(body.preferredVoiceId !== undefined ? { preferredVoiceId: body.preferredVoiceId ? String(body.preferredVoiceId) : null } : {}),
            ...(body.isDefault !== undefined ? { isDefault: Boolean(body.isDefault) } : {}),
        });
        return res.json({ success: true, style });
    } catch (err) {
        return handleError(res, err);
    }
});

router.delete('/styles/:id', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const { userId, companyId } = requireIdentity(req);
        const out = await deleteUserEditingStyle({ userId, companyId, styleId: String(req.params.id) });
        return res.json({ success: true, ...out });
    } catch (err) {
        return handleError(res, err);
    }
});

// ─── Content Calendar Multi-Date AI 2D Auto-Pilot ────────────────────────────

router.get('/calendar-automation/:calendarId', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const { companyId } = requireIdentity(req);
        const data = await listCalendarAi2dAutomations({
            companyId,
            calendarId: String(req.params.calendarId),
        });
        return res.json({ success: true, ...data });
    } catch (err) {
        return handleError(res, err);
    }
});

router.post('/calendar-automation/batch', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const { userId, companyId } = requireIdentity(req);
        const body = req.body || {};
        const out = await scheduleCalendarAi2dBatch({
            userId,
            companyId,
            calendarId: String(body.calendarId || ''),
            calendarPieceIds: Array.isArray(body.calendarPieceIds) ? body.calendarPieceIds.map(String) : [],
            provider: body.provider ? normalizeProvider(String(body.provider)) : undefined,
            styleId: body.styleId ? String(body.styleId) : null,
            skillIds: Array.isArray(body.skillIds) ? body.skillIds.map(String) : [],
            voiceMode: body.voiceMode ? String(body.voiceMode) : undefined,
            voiceId: body.voiceId ? String(body.voiceId) : undefined,
            aspectRatio: body.aspectRatio ? String(body.aspectRatio) : undefined,
            durationSec: body.durationSec !== undefined ? Number(body.durationSec) : undefined,
            postingTime: String(body.postingTime || '18:00'),
            timezone: body.timezone ? String(body.timezone) : undefined,
            leadMinutes: body.leadMinutes !== undefined ? Number(body.leadMinutes) : undefined,
            socialAccountIds: Array.isArray(body.socialAccountIds) ? body.socialAccountIds.map(String) : [],
        });
        return res.status(201).json({ success: true, ...out });
    } catch (err) {
        return handleError(res, err);
    }
});

router.delete('/calendar-automation/:calendarId/pieces', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const { companyId } = requireIdentity(req);
        const body = req.body || {};
        const pieceIds = Array.isArray(body.calendarPieceIds) ? body.calendarPieceIds.map(String) : [];
        const out = await disableCalendarAi2dBatch({
            companyId,
            calendarId: String(req.params.calendarId),
            calendarPieceIds: pieceIds,
        });
        return res.json({ success: true, ...out });
    } catch (err) {
        return handleError(res, err);
    }
});

router.post('/calendar-automation/:id/trigger-now', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const { userId, companyId } = requireIdentity(req);
        const out = await triggerCalendarAutomationNow({
            userId,
            companyId,
            automationId: String(req.params.id),
        });
        return res.status(201).json({ success: true, ...out });
    } catch (err) {
        return handleError(res, err);
    }
});

const upload = multer({
    dest: path.join(os.tmpdir(), 'trimqa-video-agent-uploads'),
    limits: { fileSize: ATTACHMENT_LIMITS.video.maxBytes }, // Enforces 300 MB hard cap at transport layer
});

// ─── Private Per-User Media Attachment Upload (Video / Image / Audio) ─────────

router.get('/upload-limits', (_req: AuthenticatedRequest, res: Response) => {
    return res.json({
        success: true,
        maxDurationSec: 300,
        limits: {
            video: { maxFiles: ATTACHMENT_LIMITS.video.maxFiles, maxMb: 300 },
            image: { maxFiles: ATTACHMENT_LIMITS.image.maxFiles, maxMb: 2 },
            audio: { maxFiles: ATTACHMENT_LIMITS.audio.maxFiles, maxMb: 10 },
        },
        voices: VOICE_CATALOG.map((v) => ({ id: v.id, label: v.label, engine: v.engine })),
    });
});

router.post('/uploads', upload.single('file'), async (req: AuthenticatedRequest, res: Response) => {
    const tempPath = req.file?.path;
    try {
        const { userId, companyId } = requireIdentity(req);
        if (!req.file) {
            throw new VideoAgentError(400, 'FILE_REQUIRED', 'Please attach a file.');
        }
        if (!isR2Configured()) {
            throw new VideoAgentError(503, 'STORAGE_UNAVAILABLE', 'Cloudflare R2 storage is not configured.');
        }

        const { category, safeFilename } = classifyAndValidateUpload({
            filename: req.file.originalname,
            mimeType: req.file.mimetype,
            sizeBytes: req.file.size,
        });

        const uploadId = crypto.randomUUID();
        const r2Key = `video-agent-uploads/${companyId}/${userId}/${uploadId}/${safeFilename}`;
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

// ─── Render Jobs (Strictly scoped to req.user.id) ─────────────────────────────

router.post('/jobs', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const { userId, companyId } = requireIdentity(req);
        const { provider, prompt, instructions, sourceAssetUrls, sourceAssets, projectId, calendarPieceId, skillIds, styleId } = req.body || {};

        let editingStyle: Awaited<ReturnType<typeof resolveEditingStyleForJob>> | null = null;
        if (styleId) {
            editingStyle = await resolveEditingStyleForJob({ userId, companyId, styleId: String(styleId) });
        }

        const effectiveSkillIds =
            Array.isArray(skillIds) && skillIds.length > 0
                ? skillIds.map(String)
                : (editingStyle?.defaultSkillIds || []);

        const resolvedSkills = await resolveSkillsForJob({
            userId,
            companyId,
            skillIds: effectiveSkillIds,
            prompt: String(prompt || ''),
            stylePreset: typeof (instructions as any)?.style === 'string' ? String((instructions as any).style) : undefined,
        });
        const mergedInstructions = {
            ...(instructions && typeof instructions === 'object' ? instructions : {}),
            selectedSkills: resolvedSkills,
            ...(editingStyle ? { editingStyle, style: editingStyle.name } : {}),
            ...(Array.isArray(sourceAssets) ? { sourceAssets } : {}),
        };
        const job = await createRenderJob({
            userId,
            companyId,
            provider: provider ? normalizeProvider(String(provider)) : undefined,
            prompt: String(prompt || ''),
            instructions: mergedInstructions,
            sourceAssetUrls: Array.isArray(sourceAssetUrls) ? sourceAssetUrls.map(String) : [],
            projectId: projectId ? String(projectId) : null,
            calendarPieceId: calendarPieceId ? String(calendarPieceId) : null,
            styleId: editingStyle ? editingStyle.id : null,
        });
        return res.status(201).json({ success: true, job });
    } catch (err) {
        return handleError(res, err);
    }
});

router.post('/jobs/:id/revise', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const { userId, companyId } = requireIdentity(req);
        const { prompt, instructions, provider } = req.body || {};
        const job = await reviseRenderJob({
            userId,
            companyId,
            jobId: String(req.params.id),
            provider: provider ? normalizeProvider(String(provider)) : undefined,
            prompt: String(prompt || ''),
            instructions: instructions && typeof instructions === 'object' ? instructions : undefined,
        });
        return res.status(201).json({ success: true, job });
    } catch (err) {
        return handleError(res, err);
    }
});

router.post('/jobs/:id/resume', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const { userId, companyId } = requireIdentity(req);
        const { provider, prompt } = req.body || {};
        const job = await resumeRenderJob({
            userId,
            companyId,
            jobId: String(req.params.id),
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
        const { userId, companyId } = requireIdentity(req);
        const jobs = await listUserRenderJobs({
            userId,
            companyId,
            limit: req.query.limit ? Number(req.query.limit) : 25,
        });
        return res.json({ success: true, jobs });
    } catch (err) {
        return handleError(res, err);
    }
});

router.get('/jobs/:id', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const { userId, companyId } = requireIdentity(req);
        const job = await getUserRenderJob({ userId, companyId, jobId: String(req.params.id) });
        return res.json({ success: true, job });
    } catch (err) {
        return handleError(res, err);
    }
});

router.post('/jobs/:id/cancel', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const { userId, companyId } = requireIdentity(req);
        const job = await cancelUserRenderJob({ userId, companyId, jobId: String(req.params.id) });
        return res.json({ success: true, job });
    } catch (err) {
        return handleError(res, err);
    }
});

router.delete('/jobs/:id', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const { userId, companyId } = requireIdentity(req);
        const out = await deleteUserRenderJob({ userId, companyId, jobId: String(req.params.id) });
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

export default router;
