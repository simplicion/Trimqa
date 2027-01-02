import assert from 'node:assert/strict';
import http from 'node:http';
import test from 'node:test';
import express from 'express';
import { createCreativeRouter } from './creative.routes';

async function startTestApp(userId: string, ownedProjectId: string) {
    const customTemplates: any[] = [];
    const sessions: any[] = [];
    const memories: any[] = [];
    const perfRecords: any[] = [];

    const mockDb = {
        project: {
            findFirst: async ({ where }: any) =>
                where.id === ownedProjectId && where.userId === userId
                    ? { id: ownedProjectId, name: 'Creator Brand' }
                    : null,
        },
        userVideoAgentAccount: {
            findMany: async () => [
                { id: 'cli_agy_1', userId, projectId: ownedProjectId, provider: 'ANTIGRAVITY', status: 'CONNECTED', isDefault: true },
            ],
        },
        carouselTemplate: {
            findMany: async ({ where }: any) =>
                customTemplates.filter((t) => t.userId === where.userId && t.projectId === where.projectId),
            findFirst: async ({ where }: any) =>
                customTemplates.find(
                    (t) =>
                        t.userId === where.userId &&
                        t.projectId === where.projectId &&
                        (where.id === undefined || t.id === where.id) &&
                        (where.isSystem === undefined || t.isSystem === where.isSystem) &&
                        (where.isDefault === undefined || t.isDefault === where.isDefault)
                ) || null,
            create: async ({ data }: any) => {
                const row = { id: `tpl_${customTemplates.length + 1}`, ...data, createdAt: new Date(), updatedAt: new Date() };
                customTemplates.push(row);
                return row;
            },
            updateMany: async ({ where, data }: any) => {
                let count = 0;
                for (const t of customTemplates) {
                    if (
                        t.userId === where.userId &&
                        t.projectId === where.projectId &&
                        (where.id === undefined || t.id === where.id) &&
                        (where.isSystem === undefined || t.isSystem === where.isSystem)
                    ) {
                        Object.assign(t, data);
                        count++;
                    }
                }
                return { count };
            },
            deleteMany: async ({ where }: any) => {
                const before = customTemplates.length;
                for (let i = customTemplates.length - 1; i >= 0; i--) {
                    const t = customTemplates[i];
                    if (t.id === where.id && t.userId === where.userId && t.projectId === where.projectId) {
                        customTemplates.splice(i, 1);
                    }
                }
                return { count: before - customTemplates.length };
            },
        },
        carouselRenderSession: {
            findMany: async ({ where }: any) => sessions.filter((s) => s.userId === where.userId && s.projectId === where.projectId),
            findFirst: async ({ where }: any) =>
                sessions.find((s) => s.id === where.id && s.userId === where.userId && s.projectId === where.projectId) || null,
            create: async ({ data }: any) => {
                const row = { id: `sess_${sessions.length + 1}`, ...data, slideUrlsJson: data.slideUrlsJson || [], pdfUrl: null, createdAt: new Date() };
                sessions.push(row);
                return row;
            },
        },
        carouselPerformanceRecord: {
            findMany: async ({ where }: any) => perfRecords.filter((r) => r.userId === where.userId && r.projectId === where.projectId),
            create: async ({ data }: any) => {
                const row = { id: `perf_${perfRecords.length + 1}`, ...data };
                perfRecords.push(row);
                return row;
            },
        },
        agentMemory: {
            findMany: async ({ where }: any) =>
                memories.filter((m) => m.userId === where.userId && m.projectId === where.projectId),
            findFirst: async ({ where }: any) =>
                memories.find((m) => m.userId === where.userId && m.projectId === where.projectId && m.key === where.key) || null,
            create: async ({ data }: any) => {
                const row = { id: `mem_${memories.length + 1}`, ...data };
                memories.push(row);
                return row;
            },
            updateMany: async ({ where, data }: any) => {
                let count = 0;
                for (const m of memories) {
                    if (m.id === where.id && m.userId === where.userId) {
                        Object.assign(m, data);
                        count++;
                    }
                }
                return { count };
            },
        },
    };

    const app = express();
    app.use(express.json({ limit: '5mb' }));
    app.use((req, _res, next) => {
        (req as any).user = { id: req.headers['x-test-user'] || userId };
        next();
    });
    app.use('/projects/:id/creative', createCreativeRouter(() => ({} as any), mockDb));

    const server = await new Promise<http.Server>((resolve) => {
        const s = app.listen(0, () => resolve(s));
    });
    const addr = server.address() as { port: number };
    const base = `http://127.0.0.1:${addr.port}`;
    return { server, base };
}

test('Carousel v2 routes isolate projects, list 10 flagship templates, favorite toggles, and session lifecycle', async () => {
    const { server, base } = await startTestApp('u_owner', 'proj_alpha');
    try {
        // 1. List flagship templates for owned project
        const listRes = await fetch(`${base}/projects/proj_alpha/creative/templates`);
        assert.equal(listRes.status, 200);
        const listJson: any = await listRes.json();
        assert.equal(listJson.templates.length, 10);

        // 2. Foreign project returns 404 (project isolation)
        const foreignRes = await fetch(`${base}/projects/proj_foreign/creative/templates`);
        assert.equal(foreignRes.status, 404);

        // 3. Favorite toggle persists for project
        const favRes = await fetch(`${base}/projects/proj_alpha/creative/templates/sys_scrapbook_collage_panoramic/favorite`, {
            method: 'POST',
            headers: { 'content-type': 'application/json' },
            body: JSON.stringify({ favorite: true }),
        });
        assert.equal(favRes.status, 200);
        const favListRes = await fetch(`${base}/projects/proj_alpha/creative/templates?favorite=true`);
        const favListJson: any = await favListRes.json();
        assert.equal(favListJson.templates.length, 1);
        assert.equal(favListJson.templates[0].id, 'sys_scrapbook_collage_panoramic');

        // 4. Custom reference template builder enqueues build_template with user's connected CLI
        const customRes = await fetch(`${base}/projects/proj_alpha/creative/templates/custom`, {
            method: 'POST',
            headers: { 'content-type': 'application/json' },
            body: JSON.stringify({
                name: 'Lime Agency Style',
                prompt: 'Bold purple and lime rounded cards',
                referenceUrls: ['https://cdn.example.com/ref1.png'],
            }),
        });
        assert.equal(customRes.status, 202);
        const customJson: any = await customRes.json();
        assert.equal(customJson.session.kind, 'build_template');
        assert.equal(customJson.session.provider, 'ANTIGRAVITY');

        // 5. Enqueue render_carousel session + single-slide redo
        const sessRes = await fetch(`${base}/projects/proj_alpha/creative/sessions`, {
            method: 'POST',
            headers: { 'content-type': 'application/json' },
            body: JSON.stringify({
                topicOrPrompt: 'Why Most Hooks Fail',
                templateId: 'sys_business_colorblock_cutout',
                format: 'portrait',
                slideCount: 6,
            }),
        });
        assert.equal(sessRes.status, 202);
        const sessJson: any = await sessRes.json();
        assert.equal(sessJson.session.kind, 'render_carousel');

        const redoRes = await fetch(`${base}/projects/proj_alpha/creative/sessions/${sessJson.session.id}/slides/2/regenerate`, {
            method: 'POST',
            headers: { 'content-type': 'application/json' },
            body: JSON.stringify({ instruction: 'Shorten bullet points' }),
        });
        assert.equal(redoRes.status, 202);
        const redoJson: any = await redoRes.json();
        assert.equal(redoJson.session.kind, 'regenerate_slide');

        // 6. Performance outcome logs score into learning table
        const perfRes = await fetch(`${base}/projects/proj_alpha/creative/performance`, {
            method: 'POST',
            headers: { 'content-type': 'application/json' },
            body: JSON.stringify({
                archetypeKey: 'business_colorblock_cutout',
                metrics: { views: 1000, likes: 30, comments: 4, shares: 6, saves: 14 },
            }),
        });
        assert.equal(perfRes.status, 201);
        const perfJson: any = await perfRes.json();
        assert.equal(perfJson.diagnosis, 'strong');

        // 7. Editor feedback persists & foreign project patch/feedback returns 404
        const fbRes = await fetch(`${base}/projects/proj_alpha/creative/feedback`, {
            method: 'POST',
            headers: { 'content-type': 'application/json' },
            body: JSON.stringify({ accepted: true, templateId: 'sys_business_colorblock_cutout', note: 'Great color contrast' }),
        });
        assert.equal(fbRes.status, 201);
        const foreignFb = await fetch(`${base}/projects/proj_foreign/creative/feedback`, {
            method: 'POST',
            headers: { 'content-type': 'application/json' },
            body: JSON.stringify({ accepted: true }),
        });
        assert.equal(foreignFb.status, 404);
        // 8. Private/loopback SSRF URL in custom template references is rejected with 400
        const ssrfRes = await fetch(`${base}/projects/proj_alpha/creative/templates/custom`, {
            method: 'POST',
            headers: { 'content-type': 'application/json' },
            body: JSON.stringify({
                name: 'Blocked Ref',
                prompt: 'Test ref',
                referenceUrls: ['http://169.254.169.254/latest/meta-data/'],
            }),
        });
        assert.equal(ssrfRes.status, 400);
        const ssrfJson: any = await ssrfRes.json();
        assert.equal(ssrfJson.code, 'INVALID_REFERENCE_URL');

        // 9. Non-AI in-place create + full PATCH edit + set-default + single-slide regen parent state inheritance
        const directTplRes = await fetch(`${base}/projects/proj_alpha/creative/templates/custom`, {
            method: 'POST',
            headers: { 'content-type': 'application/json' },
            body: JSON.stringify({
                name: 'Fast Editorial Custom',
                prompt: 'Sharp minimalist layout',
                colorGuidelines: 'Cream #FAF8F5 with Blue #2563EB accent',
                renderTier: 'fast',
                aspectRatio: '1:1',
                slideCountDefault: 5,
                defaultSkillIds: ['carousel-hook-psychology', 'carousel-cta-conversion'],
                useBrandIdentity: false,
                buildWithAi: false,
            }),
        });
        assert.equal(directTplRes.status, 201);
        const directTplJson: any = await directTplRes.json();
        const customTplId = directTplJson.template.id;
        assert.equal(directTplJson.template.renderTier, 'fast');
        assert.equal(directTplJson.template.aspectRatio, '1:1');

        const patchRes = await fetch(`${base}/projects/proj_alpha/creative/templates/${customTplId}`, {
            method: 'PATCH',
            headers: { 'content-type': 'application/json' },
            body: JSON.stringify({
                name: 'Updated Editorial Custom',
                slideCountDefault: 7,
                useBrandIdentity: true,
                toolOverrides: { rembg_cutout: 'force_off' },
            }),
        });
        assert.equal(patchRes.status, 200);
        const patchJson: any = await patchRes.json();
        assert.equal(patchJson.updated.slideCountDefault, 7);

        const defRes = await fetch(`${base}/projects/proj_alpha/creative/templates/${customTplId}/set-default`, {
            method: 'POST',
            headers: { 'content-type': 'application/json' },
            body: JSON.stringify({}),
        });
        assert.equal(defRes.status, 200);
        const defJson: any = await defRes.json();
        assert.equal(defJson.defaultTemplateId, customTplId);

        // Enqueue session with omitted templateId -> automatically picks project default & its tier/slides/format
        const autoSessRes = await fetch(`${base}/projects/proj_alpha/creative/sessions`, {
            method: 'POST',
            headers: { 'content-type': 'application/json' },
            body: JSON.stringify({
                topicOrPrompt: 'Auto-default carousel test',
            }),
        });
        assert.equal(autoSessRes.status, 202);
        const autoSessJson: any = await autoSessRes.json();
        assert.equal(autoSessJson.session.templateId, customTplId);
        assert.equal(autoSessJson.session.format, 'square');
        assert.equal(autoSessJson.session.slideCount, 7);

        // Verify regenerate_slide preserves parentSessionId & regenerateSlideIndex
        const regen2 = await fetch(`${base}/projects/proj_alpha/creative/sessions/${autoSessJson.session.id}/slides/1/regenerate`, {
            method: 'POST',
            headers: { 'content-type': 'application/json' },
            body: JSON.stringify({ instruction: 'Tighten headline' }),
        });
        assert.equal(regen2.status, 202);
        const regen2Json: any = await regen2.json();
        assert.equal(regen2Json.session.parentSessionId, autoSessJson.session.id);
        assert.equal(regen2Json.session.regenerateSlideIndex, 1);

        // 10. Out-of-bounds slide index rejected with 400 + GET template/capsule + DELETE cleanup
        const badIdx = await fetch(`${base}/projects/proj_alpha/creative/sessions/${autoSessJson.session.id}/slides/99/regenerate`, {
            method: 'POST',
            headers: { 'content-type': 'application/json' },
            body: JSON.stringify({ instruction: 'Out of bounds' }),
        });
        assert.equal(badIdx.status, 400);
        const badIdxJson: any = await badIdx.json();
        assert.equal(badIdxJson.code, 'INVALID_SLIDE_INDEX');

        const getTplRes = await fetch(`${base}/projects/proj_alpha/creative/templates/${customTplId}`);
        assert.equal(getTplRes.status, 200);

        const capRes = await fetch(`${base}/projects/proj_alpha/creative/sessions/${autoSessJson.session.id}/capsule`);
        assert.equal(capRes.status, 200);

        const delRes = await fetch(`${base}/projects/proj_alpha/creative/templates/${customTplId}`, {
            method: 'DELETE',
        });
        assert.equal(delRes.status, 200);
    } finally {
        server.closeAllConnections?.();
        await new Promise<void>((resolve) => server.close(() => resolve()));
    }
});
