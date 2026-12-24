import { Router, Response } from 'express';
import crypto from 'crypto';
import { prisma } from '@workspace/db';
import { AuthenticatedRequest } from '../../../middleware/auth';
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

const router = Router();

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

// ─── Render Jobs (Strictly scoped to req.user.id) ─────────────────────────────

router.post('/jobs', async (req: AuthenticatedRequest, res: Response) => {
    try {
        const { userId, companyId } = requireIdentity(req);
        const { provider, prompt, instructions, sourceAssetUrls, projectId, calendarPieceId, skillIds } = req.body || {};
        const resolvedSkills = await resolveSkillsForJob({
            userId,
            companyId,
            skillIds: Array.isArray(skillIds) ? skillIds.map(String) : [],
        });
        const mergedInstructions = {
            ...(instructions && typeof instructions === 'object' ? instructions : {}),
            selectedSkills: resolvedSkills,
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
        const job = await createRenderJob({
            userId,
            companyId,
            provider: provider ? normalizeProvider(String(provider)) : undefined,
            parentJobId: String(req.params.id),
            prompt: String(prompt || ''),
            instructions: instructions && typeof instructions === 'object' ? instructions : {},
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
