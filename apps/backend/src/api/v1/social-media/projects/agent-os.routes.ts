/**
 * Social OS endpoints, mounted at /api/v1/social-media/projects/:id
 *
 *   GET    /agent-runs?limit=            recent agent runs of the project (Director, Autopilot, Creative, Publisher)
 *   GET    /agent-runs/:runId            events of one run {id, runId, type, ts, payload}
 *   POST   /media-index                  upsert [{assetId, kind, text, startMs?, endMs?, url?}] (text only; media stays on device)
 *   POST   /media-search                 {query, limit?} -> {results:[{assetId, kind, text, startMs, endMs, url, score}]}
 *   GET    /agent-memory?kind=&limit=    remembered preferences / feedback / performance
 *   POST   /agent-memory/feedback        {accepted, agent?, runId?, summary?, operations?, note?}
 *   POST   /agent-memory/preferences     {text} -> preferences parsed from the text and remembered
 *   POST   /agent-memory/performance     {platform, postId?, format?, pillar?, hookType?, metrics}
 *   DELETE /agent-memory/:memoryId
 *
 * User-scoped tenant = the authenticated user (JWT only). Every call first checks that the project belongs to the user
 * (404 PROJECT_NOT_FOUND otherwise) and every query is filtered by userId AND projectId.
 */
import { Router, Request, Response } from 'express';
import { userOfRequest, sendRouteError } from '../route-errors';

export interface AgentOsDeps {
    db: any;
    eventStore: {
        listRuns(scope: { userId: string; projectId: string }, limit: number): Promise<any[]>;
        listEvents(scope: { userId: string; projectId: string }, runId: string): Promise<any[]>;
    } | null;
    memory: any;
    mediaIndex: any;
    requireProject: (db: any, projectId: string, userId: string) => Promise<unknown>;
}

export function defaultAgentOsDeps(): AgentOsDeps {
    const sm = require('@workspace/social-media');
    const runs = require('@workspace/ai/agent-runs');
    const { prisma } = require('@workspace/db');
    return {
        db: prisma,
        eventStore: runs.getDefaultAgentEventStore(),
        memory: new sm.AgentMemoryService(),
        mediaIndex: new sm.MediaIndexService(),
        requireProject: sm.requireSocialProject,
    };
}

const publicEvent = (e: any) => ({ id: e.id, runId: e.runId, type: e.type, ts: e.ts, payload: e.payload ?? {} });
const publicMemory = (m: any) => ({ id: m.id, kind: m.kind, scope: m.scope, key: m.key ?? null, text: m.text, payload: m.payload ?? null, createdAt: m.createdAt, updatedAt: m.updatedAt });

export function createAgentOsRouter(getDeps: () => AgentOsDeps = defaultAgentOsDeps) {
    const router = Router({ mergeParams: true });
    let cached: AgentOsDeps | null = null;
    const deps = () => (cached ||= getDeps());

    /** Resolves {userId, projectId} after the ownership check, or answers the error itself. */
    async function scope(req: Request, res: Response): Promise<{ userId: string; projectId: string } | null> {
        const userId = userOfRequest(req);
        if (!userId) {
            res.status(401).json({ success: false, code: 'UNAUTHORIZED', error: 'User authentication required' });
            return null;
        }
        const projectId = String((req.params as any).id || '');
        try {
            await deps().requireProject(deps().db, projectId, userId);
            return { userId, projectId };
        } catch (err) {
            sendRouteError(res, err, 'agent-os');
            return null;
        }
    }

    router.get('/agent-runs', async (req, res) => {
        const s = await scope(req, res);
        if (!s) return;
        try {
            const store = deps().eventStore;
            if (!store) return res.status(503).json({ success: false, code: 'AGENT_EVENTS_NOT_CONFIGURED', error: 'The agent event log is not available on this server (AgentRunEvent table missing).' });
            const n = Number(req.query.limit);
            const limit = Number.isInteger(n) && n > 0 ? Math.min(n, 100) : 20;
            res.json({ success: true, runs: await store.listRuns(s, limit) });
        } catch (err) {
            sendRouteError(res, err, 'agent-runs');
        }
    });

    router.get('/agent-runs/:runId', async (req, res) => {
        const s = await scope(req, res);
        if (!s) return;
        try {
            const store = deps().eventStore;
            if (!store) return res.status(503).json({ success: false, code: 'AGENT_EVENTS_NOT_CONFIGURED', error: 'The agent event log is not available on this server (AgentRunEvent table missing).' });
            const runId = String(req.params.runId || '');
            if (!runId || runId.length > 64) return res.status(400).json({ success: false, code: 'VALIDATION_FAILED', error: 'runId is required' });
            const events = await store.listEvents(s, runId);
            if (!events.length) return res.status(404).json({ success: false, code: 'RUN_NOT_FOUND', error: 'Run not found' });
            res.json({ success: true, runId, events: events.map(publicEvent) });
        } catch (err) {
            sendRouteError(res, err, 'agent-run');
        }
    });

    router.post('/media-index', async (req, res) => {
        const s = await scope(req, res);
        if (!s) return;
        try {
            const r = await deps().mediaIndex.upsert(s.projectId, s.userId, req.body);
            res.json({ success: true, ...r });
        } catch (err) {
            sendRouteError(res, err, 'media-index');
        }
    });

    router.post('/media-search', async (req, res) => {
        const s = await scope(req, res);
        if (!s) return;
        try {
            const r = await deps().mediaIndex.search(s.projectId, s.userId, req.body);
            res.json({ success: true, results: r.results });
        } catch (err) {
            sendRouteError(res, err, 'media-search');
        }
    });

    router.get('/agent-memory', async (req, res) => {
        const s = await scope(req, res);
        if (!s) return;
        try {
            const n = Number(req.query.limit);
            const items = await deps().memory.list(s.projectId, s.userId, { kind: typeof req.query.kind === 'string' ? req.query.kind : undefined, limit: Number.isInteger(n) ? n : undefined });
            res.json({ success: true, items: items.map(publicMemory) });
        } catch (err) {
            sendRouteError(res, err, 'agent-memory');
        }
    });

    router.post('/agent-memory/feedback', async (req, res) => {
        const s = await scope(req, res);
        if (!s) return;
        try {
            const item = await deps().memory.recordFeedback(s.projectId, s.userId, req.body || {});
            res.status(201).json({ success: true, item: publicMemory(item) });
        } catch (err) {
            sendRouteError(res, err, 'agent-memory-feedback');
        }
    });

    router.post('/agent-memory/preferences', async (req, res) => {
        const s = await scope(req, res);
        if (!s) return;
        try {
            const text = typeof req.body?.text === 'string' ? req.body.text.slice(0, 1000) : '';
            if (!text.trim()) return res.status(400).json({ success: false, code: 'VALIDATION_FAILED', error: 'text is required' });
            const remembered = await deps().memory.rememberPreferencesFrom(s.projectId, s.userId, text);
            res.json({ success: true, remembered });
        } catch (err) {
            sendRouteError(res, err, 'agent-memory-preferences');
        }
    });

    router.post('/agent-memory/performance', async (req, res) => {
        const s = await scope(req, res);
        if (!s) return;
        try {
            const item = await deps().memory.recordPerformance(s.projectId, s.userId, req.body || {});
            res.status(201).json({ success: true, item: publicMemory(item) });
        } catch (err) {
            sendRouteError(res, err, 'agent-memory-performance');
        }
    });

    router.delete('/agent-memory/:memoryId', async (req, res) => {
        const s = await scope(req, res);
        if (!s) return;
        try {
            await deps().memory.forget(s.projectId, s.userId, String(req.params.memoryId));
            res.json({ success: true });
        } catch (err) {
            sendRouteError(res, err, 'agent-memory-delete');
        }
    });

    return router;
}

export default createAgentOsRouter();
