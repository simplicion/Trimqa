import assert from 'node:assert/strict';
import { test } from 'node:test';
import { prisma } from '@workspace/db';
import {
    connectAgentApiKey,
    createRenderJob,
    disconnectAgentProvider,
    getUserRenderJob,
    listUserAgentAccounts,
    listUserRenderJobs,
    resumeRenderJob,
    reviseRenderJob,
} from './video-agent.service';
import {
    loadProjectVideoContextAndMemory,
    recordVideoPreferenceSignal,
} from './video-agent-learning.service';
import { createCustomVideoSkill, listUserVideoSkills, updateCustomVideoSkill } from './video-agent-skills.service';
import {
    createUserEditingStyle,
    deleteUserEditingStyle,
    listUserEditingStyles,
    resolveEditingStyleForJob,
    setDefaultTemplate,
} from './video-agent-styles.service';
import { validateJobInstructionsAndAssets } from './video-agent-guard';

test('strict per-project isolation for connected agents, render jobs, styles, and custom skills', async () => {
    process.env.VIDEO_AGENT_VAULT_KEY = process.env.VIDEO_AGENT_VAULT_KEY || 'test-secret-key-for-project-isolation';
    const db = prisma as any;

    const origAccount = db.userVideoAgentAccount;
    const origJob = db.videoRenderJob;
    const origStyle = db.videoAgentStyle;
    const origSkill = db.videoAgentSkill;
    const origUser = db.user;
    const origProject = db.project;
    const origMemory = db.agentMemory;

    const accounts: any[] = [];
    const jobs: any[] = [];
    const styles: any[] = [];
    const skills: any[] = [];
    const memories: any[] = [];

    const matchWhere = (row: any, where: any = {}) => {
        for (const [k, v] of Object.entries(where)) {
            if (k === 'status' && v && typeof v === 'object' && Array.isArray((v as any).in)) {
                if (!(v as any).in.includes(row.status)) return false;
                continue;
            }
            if (k === 'userId_projectId_provider' && v && typeof v === 'object') {
                const key = v as any;
                if (row.userId !== key.userId || row.projectId !== key.projectId || row.provider !== key.provider) {
                    return false;
                }
                continue;
            }
            if (row[k] !== v) return false;
        }
        return true;
    };

    db.userVideoAgentAccount = {
        findMany: async ({ where }: any) => accounts.filter((a) => matchWhere(a, where)),
        findFirst: async ({ where }: any) => accounts.find((a) => matchWhere(a, where)) ?? null,
        count: async ({ where }: any) => accounts.filter((a) => matchWhere(a, where)).length,
        upsert: async ({ where, update, create }: any) => {
            const existing = accounts.find((a) => matchWhere(a, where));
            if (existing) {
                Object.assign(existing, update);
                return existing;
            }
            const created = { id: `acc_${accounts.length + 1}`, ...create };
            accounts.push(created);
            return created;
        },
        update: async ({ where, data }: any) => {
            const row = accounts.find((a) => a.id === where.id);
            Object.assign(row, data);
            return row;
        },
    };

    db.videoRenderJob = {
        findMany: async ({ where }: any) => jobs.filter((j) => matchWhere(j, where)),
        findFirst: async ({ where }: any) => jobs.find((j) => matchWhere(j, where)) ?? null,
        count: async ({ where }: any) => jobs.filter((j) => matchWhere(j, where)).length,
        create: async ({ data }: any) => {
            const created = {
                id: `job_${jobs.length + 1}`,
                queuedAt: new Date(),
                updatedAt: new Date(),
                ...data,
            };
            jobs.push(created);
            return created;
        },
        update: async ({ where, data }: any) => {
            const row = jobs.find((j) => j.id === where.id);
            Object.assign(row, data, { updatedAt: new Date() });
            return row;
        },
    };

    db.videoAgentStyle = {
        findMany: async ({ where }: any) => styles.filter((s) => matchWhere(s, where)),
        findFirst: async ({ where }: any) => styles.find((s) => matchWhere(s, where)) ?? null,
        updateMany: async ({ where, data }: any) => {
            for (const s of styles) {
                if (matchWhere(s, where)) Object.assign(s, data);
            }
        },
        create: async ({ data }: any) => {
            const created = { id: `style_${styles.length + 1}`, createdAt: new Date(), updatedAt: new Date(), ...data };
            styles.push(created);
            return created;
        },
        count: async ({ where }: any) => styles.filter((s) => matchWhere(s, where)).length,
        update: async ({ where, data }: any) => {
            const row = styles.find((s) => s.id === where.id);
            if (row) Object.assign(row, data, { updatedAt: new Date() });
            return row;
        },
    };

    db.agentMemory = {
        findMany: async ({ where }: any) =>
            memories.filter((m) => {
                if (m.userId !== where.userId || m.projectId !== where.projectId) return false;
                if (where.kind && m.kind !== where.kind) return false;
                if (where.scope?.in && !where.scope.in.includes(m.scope)) return false;
                return true;
            }),
        findFirst: async ({ where }: any) => memories.find((m) => matchWhere(m, where)) ?? null,
        create: async ({ data }: any) => {
            const created = { id: `mem_${memories.length + 1}`, createdAt: new Date(), updatedAt: new Date(), ...data };
            memories.push(created);
            return created;
        },
        update: async ({ where, data }: any) => {
            const row = memories.find((m) => m.id === where.id);
            if (row) Object.assign(row, data, { updatedAt: new Date() });
            return row;
        },
    };

    db.videoAgentSkill = {
        findMany: async ({ where }: any) =>
            skills.filter((s) => s.userId === where.userId && s.projectId === where.projectId),
        findFirst: async ({ where }: any) => skills.find((s) => matchWhere(s, where)) ?? null,
        create: async ({ data }: any) => {
            const created = { id: `skill_${skills.length + 1}`, createdAt: new Date(), updatedAt: new Date(), ...data };
            skills.push(created);
            return created;
        },
    };

    db.user = {
        findUnique: async () => ({
            id: 'user_multi_proj',
            subscriptionStatus: 'active',
            trialEndDate: new Date(Date.now() + 2 * 86400_000),
            billingMetadata: {
                creatorPass: {
                    planId: 'pro_1500',
                    status: 'ACTIVE',
                    expiresAt: new Date(Date.now() + 30 * 86400_000).toISOString(),
                },
            },
        }),
    };
    db.project = {
        findMany: async () => [
            { id: 'proj_alpha', userId: 'user_multi_proj', projectType: 'social_media', deletedAt: null, createdAt: new Date(0) },
            { id: 'proj_beta', userId: 'user_multi_proj', projectType: 'social_media', deletedAt: null, createdAt: new Date(1000) },
        ],
    };

    try {
        const userId = 'user_multi_proj';
        const projA = 'proj_alpha';
        const projB = 'proj_beta';

        // 1. Connect Antigravity ONLY in Project A
        await connectAgentApiKey({
            userId,
            projectId: projA,
            provider: 'ANTIGRAVITY',
            apiKey: 'AIzaSyProjectAlphaKey123456',
            accountLabel: 'Alpha Key',
        });

        const snapA = await listUserAgentAccounts(userId, projA);
        const snapB = await listUserAgentAccounts(userId, projB);
        assert.equal(snapA.hasConnectedAgent, true);
        // Project B auto-activates KILO_CODE (Primary) + OPENCODE ($0 free starters),
        // while Project A's ANTIGRAVITY credential remains strictly isolated from Project B.
        assert.equal(snapB.defaultProvider, 'KILO_CODE');
        assert.equal(snapB.accounts.find((a) => a.provider === 'KILO_CODE')?.connected, true);
        assert.equal(snapB.accounts.find((a) => a.provider === 'OPENCODE')?.connected, true);
        assert.equal(snapB.accounts.find((a) => a.provider === 'ANTIGRAVITY')?.connected, false,
            'Project A ANTIGRAVITY credentials must never leak into Project B');

        // 2. Disconnecting Project B's free starters keeps them DISCONNECTED and rejects createRenderJob
        // even while Project A still has ANTIGRAVITY + starters connected.
        await disconnectAgentProvider({ userId, projectId: projB, provider: 'KILO_CODE' });
        await disconnectAgentProvider({ userId, projectId: projB, provider: 'OPENCODE' });
        const snapBAfterDisconnect = await listUserAgentAccounts(userId, projB);
        assert.equal(snapBAfterDisconnect.hasConnectedAgent, false,
            'Explicitly disconnected starter agents stay disconnected on subsequent listUserAgentAccounts');

        await assert.rejects(
            createRenderJob({
                userId,
                projectId: projB,
                prompt: 'Explain quarterly revenue in crisp 2D motion graphics.',
            }),
            (err: any) => err?.code === 'AGENT_NOT_CONNECTED'
        );

        // 3. Job created in Project A stays invisible in Project B & blocks cross-project lookup/resume
        const jobA = await createRenderJob({
            userId,
            projectId: projA,
            prompt: 'Explain SaaS retention loop with white orange clean cards.',
        });

        const jobsInA = await listUserRenderJobs({ userId, projectId: projA });
        const jobsInB = await listUserRenderJobs({ userId, projectId: projB });
        assert.equal(jobsInA.length, 1);
        assert.equal(jobsInA[0].id, jobA.id);
        assert.equal(jobsInB.length, 0, 'Project A videos must never appear in Project B');

        await assert.rejects(
            getUserRenderJob({ userId, jobId: jobA.id, projectId: projB }),
            (err: any) => err?.code === 'JOB_NOT_FOUND'
        );
        await assert.rejects(
            resumeRenderJob({ userId, jobId: jobA.id, projectId: projB }),
            (err: any) => err?.code === 'JOB_NOT_FOUND'
        );

        // 3b. Resuming a failed/paused job with saved checkpoint updates the EXACT SAME card in place
        const rawJobA = jobs.find((j) => j.id === jobA.id);
        rawJobA.status = 'FAILED';
        rawJobA.errorCode = 'AGENT_AUTH_EXPIRED';
        rawJobA.errorMessage = 'Your linked AI account session expired.';
        rawJobA.sourceBundleKey = 'video-agent/checkpoints/projA/job_1.tar.gz';
        rawJobA.completedAt = new Date();
        rawJobA.progressPercent = 48;

        await connectAgentApiKey({
            userId,
            projectId: projA,
            provider: 'CLINE_CLI',
            apiKey: 'sk-openrouter-test-key-123456',
            gatewayId: 'openrouter_free',
        });

        const resumedA = await resumeRenderJob({
            userId,
            jobId: jobA.id,
            projectId: projA,
            provider: 'CLINE_CLI',
        });
        assert.equal(resumedA.id, jobA.id, 'Continue Video must reuse the exact same job card ID');
        assert.equal(jobs.filter((j) => j.projectId === projA).length, 1, 'No duplicate card row created on resume');
        assert.equal(resumedA.status, 'QUEUED');
        assert.equal(resumedA.provider, 'CLINE_CLI');
        assert.equal(resumedA.errorMessage, null);
        assert.equal(resumedA.hasSourceBundle, true, 'Saved checkpoint bundle stays intact across resume');

        // 4. Editing styles and custom skills stay strictly isolated between Project A and Project B
        await createUserEditingStyle({
            userId,
            projectId: projA,
            name: 'Alpha Studio Style',
            guidelinesPrompt: 'White and orange clean geometric slides',
        });
        await createCustomVideoSkill({
            userId,
            projectId: projA,
            name: 'Alpha Kinetic Cards',
            description: 'Custom kinetic layout',
            instructionsMd: 'Use bold kinetic callout cards with 0.25s ease-out slides.',
        });

        const stylesA = await listUserEditingStyles({ userId, projectId: projA });
        const stylesB = await listUserEditingStyles({ userId, projectId: projB });
        const customA = stylesA.filter((s) => !s.isOfficial);
        const customB = stylesB.filter((s) => !s.isOfficial);
        assert.equal(customA.length, 1);
        assert.equal(customB.length, 0, 'Custom editing styles from Project A must not leak into Project B');

        const skillsA = await listUserVideoSkills({ userId, projectId: projA });
        const skillsB = await listUserVideoSkills({ userId, projectId: projB });
        assert.equal(skillsA.skills.some((s) => s.isCustom && s.name === 'Alpha Kinetic Cards'), true);
        assert.equal(skillsB.skills.some((s) => s.isCustom), false, 'Custom skills must not leak across projects');

        // 5. Cross-project style/skill mutation & resolution throw 404 even for the same owner
        const styleA = customA[0];
        const customSkillA = skillsA.skills.find((s) => s.isCustom)!;
        await assert.rejects(
            resolveEditingStyleForJob({ userId, projectId: projB, styleId: styleA.id }),
            (err: any) => err?.code === 'STYLE_NOT_FOUND'
        );
        await assert.rejects(
            updateCustomVideoSkill({ userId, projectId: projB, skillId: customSkillA.id, name: 'Stolen' }),
            (err: any) => err?.code === 'SKILL_NOT_FOUND'
        );
        await assert.rejects(
            reviseRenderJob({ userId, parentJobId: jobA.id, projectId: projB, prompt: 'Attempt cross-project revise' }),
            (err: any) => err?.code === 'JOB_NOT_FOUND'
        );

        // 6. Continuous per-project AI learning (AgentMemory + learnedNotesMd) stays 100% isolated inside Project A
        await recordVideoPreferenceSignal({
            userId,
            projectId: projA,
            revisionPrompt: 'Make captions bigger and bold, keep spoken voice in Hinglish and screen text in English, softer music',
            changedFields: ['Captions', 'Voice'],
            instructions: { voiceId: 'gemini_in_kabir', aspectRatio: '9:16', style: 'clean_white_orange' },
        });

        const learnedA = await loadProjectVideoContextAndMemory({ userId, projectId: projA });
        const learnedB = await loadProjectVideoContextAndMemory({ userId, projectId: projB });
        assert.equal(learnedA.preferredVoiceId, 'gemini_in_kabir');
        assert.ok(learnedA.learnedPreferencesMd?.includes('Hinglish'));
        assert.ok(learnedA.learnedPreferencesMd?.includes('bold'));
        assert.equal(learnedB.preferredVoiceId, null, 'Project A learned voice must never leak into Project B');
        assert.equal(learnedB.learnedPreferencesMd, null, 'Project A learned revision memory must never leak into Project B');

        // 7. Un-scoped grouped listing never merges jobs across different projects into the same family
        const crossProj = await listUserRenderJobs({ userId, grouped: true });
        assert.equal(crossProj.length, 1);
        assert.equal(crossProj[0].projectId, projA);
    } finally {
        db.userVideoAgentAccount = origAccount;
        db.videoRenderJob = origJob;
        db.videoAgentStyle = origStyle;
        db.videoAgentSkill = origSkill;
        db.user = origUser;
        db.project = origProject;
        db.agentMemory = origMemory;
    }
});

test('per-project Official default isolation, Custom default lifecycle & independent denoiseVoice guard', async () => {
    const db = prisma as any;
    const origStyle = db.videoAgentStyle;
    const origUser = db.user;
    const origCap = db.videoAgentTemplateCapsule;

    const styles: any[] = [];
    const capsules: any[] = [
        { id: 'cap_1', userId: 'u_def', projectId: 'proj_A', templateId: 'custom_1', capsuleR2Key: 'video-agent/capsules/u_def/proj_A/custom_1/capsule.tar.gz', renderCount: 2 },
    ];
    let billingMeta: Record<string, any> = {};

    db.videoAgentStyle = {
        findMany: async ({ where }: any) => styles.filter((s) => s.userId === where.userId && s.projectId === where.projectId),
        findFirst: async ({ where }: any) => styles.find((s) => s.id === where.id && s.userId === where.userId && s.projectId === where.projectId) ?? null,
        create: async ({ data }: any) => {
            const row = { id: `custom_${styles.length + 1}`, createdAt: new Date(), updatedAt: new Date(), ...data };
            styles.push(row);
            return row;
        },
        updateMany: async ({ where, data }: any) => {
            let count = 0;
            for (const s of styles) {
                if (s.userId === where.userId && s.projectId === where.projectId) {
                    Object.assign(s, data);
                    count++;
                }
            }
            return { count };
        },
        update: async ({ where, data }: any) => {
            const row = styles.find((s) => s.id === where.id);
            Object.assign(row, data);
            return row;
        },
        delete: async ({ where }: any) => {
            const idx = styles.findIndex((s) => s.id === where.id);
            const [removed] = styles.splice(idx, 1);
            return removed;
        },
    };
    db.user = {
        findUnique: async () => ({ id: 'u_def', billingMetadata: billingMeta }),
        update: async ({ data }: any) => {
            billingMeta = data.billingMetadata;
            return { id: 'u_def', billingMetadata: billingMeta };
        },
    };
    db.videoAgentTemplateCapsule = {
        findMany: async ({ where }: any) => capsules.filter((c) => c.userId === where.userId && c.templateId === where.templateId),
        deleteMany: async ({ where }: any) => {
            for (let i = capsules.length - 1; i >= 0; i--) {
                if (capsules[i].userId === where.userId && capsules[i].templateId === where.templateId) {
                    capsules.splice(i, 1);
                }
            }
            return { count: 1 };
        },
    };

    try {
        // Project A sets Official 3D as default -> Project B MUST stay at editorial white-orange (no cross-project leak!)
        await setDefaultTemplate({ userId: 'u_def', projectId: 'proj_A', templateId: 'official_3d_pbr_cinematic' });
        const listA = await listUserEditingStyles({ userId: 'u_def', projectId: 'proj_A' });
        const listB = await listUserEditingStyles({ userId: 'u_def', projectId: 'proj_B' });
        assert.equal(listA.find((t) => t.id === 'official_3d_pbr_cinematic')?.isDefault, true);
        assert.equal(listB.find((t) => t.id === 'official_2d_editorial_white_orange')?.isDefault, true);
        assert.equal(listB.find((t) => t.id === 'official_3d_pbr_cinematic')?.isDefault, false);

        // Creating a Custom default clears Project A official default cleanly, and deleting it cascades capsule & resets default cleanly
        const custom = await createUserEditingStyle({
            userId: 'u_def',
            projectId: 'proj_A',
            name: 'My Clean Style',
            guidelinesPrompt: 'Bold kinetic typography',
            isDefault: true,
        });
        assert.equal(custom.isDefault, true);
        const listAAfterCustom = await listUserEditingStyles({ userId: 'u_def', projectId: 'proj_A' });
        assert.equal(listAAfterCustom.find((t) => t.id === custom.id)?.isDefault, true);
        assert.equal(listAAfterCustom.find((t) => t.id === 'official_3d_pbr_cinematic')?.isDefault, false);

        await deleteUserEditingStyle({ userId: 'u_def', projectId: 'proj_A', styleId: custom.id });
        const listAAfterDel = await listUserEditingStyles({ userId: 'u_def', projectId: 'proj_A' });
        assert.equal(listAAfterDel.find((t) => t.id === 'official_2d_editorial_white_orange')?.isDefault, true);
        assert.equal(capsules.length, 0, 'Deleting custom template must cascade clean its private capsules');

        // Verify Clean Audio (denoiseVoice) works independently even when Upscale & Beauty Polish (enhanceMedia) is OFF
        const guarded = validateJobInstructionsAndAssets({
            userId: 'u_def',
            instructions: {
                inputMode: 'audio',
                enhanceMedia: false,
                denoiseVoice: true,
                stabilizeVolume: true,
            },
        });
        assert.equal(guarded.instructions.enhanceMedia, false);
        assert.equal(guarded.instructions.denoiseVoice, true, 'denoiseVoice must remain ON independently of enhanceMedia');
        assert.equal(guarded.instructions.voiceMode, 'custom_audio', 'audio alias must enforce custom_audio');
    } finally {
        db.videoAgentStyle = origStyle;
        db.user = origUser;
        db.videoAgentTemplateCapsule = origCap;
    }
});
